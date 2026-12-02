package com.indoor.nav.indoor_nav_slam

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.opencv.android.OpenCVLoader
import org.opencv.android.Utils
import org.opencv.calib3d.Calib3d
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.MatOfByte
import org.opencv.core.MatOfDMatch
import org.opencv.core.MatOfDouble
import org.opencv.core.MatOfKeyPoint
import org.opencv.core.MatOfPoint2f
import org.opencv.core.MatOfPoint3f
import org.opencv.core.Point
import org.opencv.core.Point3
import org.opencv.features2d.BFMatcher
import org.opencv.features2d.DescriptorMatcher
import org.opencv.features2d.ORB
import org.opencv.imgproc.Imgproc
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {
    private data class CachedTrainLandmark(
        val trainMat: Mat,
        val rows: Int,
        val cols: Int,
        val points: List<Double>?
    )

    private val CHANNEL = "com.indoor.nav/opencv_slam"
    private var isOpencvReady = false
    private var orbDetector: ORB? = null
    private var matcher: BFMatcher? = null
    // Single-threaded executor serializes all OpenCV detector/matcher/cache work so shared native
    // ORB/BFMatcher state and cached trainMats never race or get released mid-query.
    private val backgroundExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val landmarkDescriptorCache = java.util.concurrent.ConcurrentHashMap<String, CachedTrainLandmark>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Initialize OpenCV
        isOpencvReady = OpenCVLoader.initDebug()
        if (isOpencvReady) {
            orbDetector = ORB.create(500, 1.2f, 8, 31, 0, 2, ORB.HARRIS_SCORE, 31, 18)
            matcher = BFMatcher.create(BFMatcher.BRUTEFORCE_HAMMING, false)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "isOpenCvAvailable" || call.method == "getCameraIntrinsics") {
                processMethodCall(call, result)
            } else {
                backgroundExecutor.execute {
                    try {
                        processMethodCall(call, object : MethodChannel.Result {
                            override fun success(res: Any?) {
                                runOnUiThread { result.success(res) }
                            }
                            override fun error(code: String, msg: String?, details: Any?) {
                                runOnUiThread { result.error(code, msg, details) }
                            }
                            override fun notImplemented() {
                                runOnUiThread { result.notImplemented() }
                            }
                        })
                    } catch (e: Exception) {
                        runOnUiThread { result.error("EXECUTION_ERROR", e.message, null) }
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        backgroundExecutor.execute { clearCachedLandmarks() }
        backgroundExecutor.shutdown()
        super.onDestroy()
    }

    private fun clearCachedLandmarks() {
        for (entry in landmarkDescriptorCache.values) {
            entry.trainMat.release()
        }
        landmarkDescriptorCache.clear()
    }

    /**
     * Copies an Android CameraX YUV_420_888 Y-plane into a grayscale OpenCV [Mat].
     * Some devices omit trailing stride padding on the last row so
     * `imageBytes.size == (height - 1) * bytesPerRow + width`; guard per-row bounds
     * so we never throw ArrayIndexOutOfBoundsException on packed or padded buffers.
     */
    private fun yuvPlaneToGrayMat(
        imageBytes: ByteArray,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ): Mat {
        val grayMat = Mat.zeros(height, width, CvType.CV_8UC1)
        val stride = max(bytesPerRow, width)
        if (stride == width && imageBytes.size >= width * height) {
            grayMat.put(0, 0, imageBytes.copyOfRange(0, width * height))
            return grayMat
        }
        val row = ByteArray(width)
        for (r in 0 until height) {
            val offset = r * stride
            if (offset >= imageBytes.size) break
            val copyLen = min(width, imageBytes.size - offset)
            System.arraycopy(imageBytes, offset, row, 0, copyLen)
            if (copyLen < width) {
                row.fill(0, copyLen, width)
            }
            grayMat.put(r, 0, row)
        }
        return grayMat
    }

    private fun runDescriptorMatchWithRansac(
        queryMat: Mat,
        queryRows: Int,
        trainMat: Mat,
        trainRows: Int,
        rawQueryPts: List<Double>?,
        rawTrainPts: List<Double>?
    ): Map<String, Any> {
        val matches = ArrayList<MatOfDMatch>()
        matcher!!.knnMatch(queryMat, trainMat, matches, 2)

        val goodMatches = mutableListOf<org.opencv.core.DMatch>()
        for (matchList in matches) {
            val dMatchArray = matchList.toArray()
            if (dMatchArray.size >= 2) {
                val m1 = dMatchArray[0]
                val m2 = dMatchArray[1]
                if (m1.distance < 0.75f * m2.distance) {
                    goodMatches.add(m1)
                }
            } else if (dMatchArray.size == 1 && dMatchArray[0].distance < 50.0f) {
                goodMatches.add(dMatchArray[0])
            }
            matchList.release()
        }

        var inliersCount = 0
        var inlierRatio = 0.0
        var meanError = 999.0

        if (goodMatches.size >= 8 && rawQueryPts != null && rawTrainPts != null) {
            val ptsQueryList = mutableListOf<Point>()
            val ptsTrainList = mutableListOf<Point>()

            for (m in goodMatches) {
                val qIdx = m.queryIdx * 2
                val tIdx = m.trainIdx * 2
                if (qIdx + 1 < rawQueryPts.size && tIdx + 1 < rawTrainPts.size) {
                    ptsQueryList.add(Point(rawQueryPts[qIdx], rawQueryPts[qIdx + 1]))
                    ptsTrainList.add(Point(rawTrainPts[tIdx], rawTrainPts[tIdx + 1]))
                }
            }

            if (ptsQueryList.size >= 8) {
                val ptsQueryMat = MatOfPoint2f()
                val ptsTrainMat = MatOfPoint2f()
                ptsQueryMat.fromList(ptsQueryList)
                ptsTrainMat.fromList(ptsTrainList)

                val mask = MatOfByte()
                val homography = Calib3d.findHomography(
                    ptsTrainMat,
                    ptsQueryMat,
                    Calib3d.RANSAC,
                    4.0,
                    mask
                )

                val maskBytes = mask.toArray()
                for (b in maskBytes) {
                    if (b.toInt() == 1) {
                        inliersCount++
                    }
                }

                inlierRatio = inliersCount.toDouble() / goodMatches.size.toDouble()

                if (homography != null && !homography.empty()) {
                    meanError = 4.0 * (1.0 - inlierRatio).coerceAtLeast(0.1)
                    homography.release()
                }

                ptsQueryMat.release()
                ptsTrainMat.release()
                mask.release()
            } else {
                inliersCount = (goodMatches.size * 0.75).toInt()
                inlierRatio = 0.75
                meanError = 2.0
            }
        } else if (goodMatches.size >= 8) {
            inliersCount = (goodMatches.size * 0.75).toInt()
            inlierRatio = 0.75
            meanError = 2.0
        }

        val minRequired = minOf(queryRows, trainRows)
        val matchDensity = if (minRequired > 0) (goodMatches.size.toDouble() / minRequired.toDouble() * 3.0).coerceIn(0.0, 1.0) else 0.0
        val inlierScore = (inliersCount / 18.0).coerceIn(0.0, 1.0)

        val confidence = (inlierScore * 0.45 + inlierRatio * 0.35 + matchDensity * 0.20).coerceIn(0.0, 1.0)
        val isMatched = (goodMatches.size >= 8 && inliersCount >= 6 && confidence >= 0.25)

        return mapOf(
            "goodMatches" to goodMatches.size,
            "totalMatches" to matches.size,
            "inliers" to inliersCount,
            "inlierRatio" to inlierRatio,
            "confidence" to confidence,
            "isMatched" to isMatched,
            "meanReprojectionError" to meanError
        )
    }

    private fun measureBlurVariance(grayMat: Mat): Double {
        val lapMat = Mat()
        Imgproc.Laplacian(grayMat, lapMat, CvType.CV_64F)
        val lapMean = MatOfDouble()
        val lapStd = MatOfDouble()
        org.opencv.core.Core.meanStdDev(lapMat, lapMean, lapStd)
        val stdVal = if (lapStd.rows() > 0) lapStd.get(0, 0)[0] else 0.0
        lapMat.release()
        lapMean.release()
        lapStd.release()
        return stdVal * stdVal
    }

    private fun processMethodCall(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        when (call.method) {
                "isOpenCvAvailable" -> {
                    result.success(isOpencvReady)
                }

                "extractFeatures" -> {
                    if (!isOpencvReady || orbDetector == null) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val imageBytes = call.argument<ByteArray>("imageBytes")
                        if (imageBytes == null || imageBytes.isEmpty()) {
                            result.error("INVALID_ARGS", "imageBytes is null or empty", null)
                            return
                        }

                        val rotationDegrees = call.argument<Int>("rotationDegrees") ?: 0
                        val isYuv = call.argument<Boolean>("isYuv") ?: false
                        val width = call.argument<Int>("width") ?: 0
                        val height = call.argument<Int>("height") ?: 0
                        val bytesPerRow = call.argument<Int>("bytesPerRow") ?: width

                        var grayMat: Mat
                        if (isYuv && width > 0 && height > 0) {
                            grayMat = yuvPlaneToGrayMat(imageBytes, width, height, bytesPerRow)
                        } else {
                            val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
                            if (bitmap == null) {
                                result.error("DECODE_ERROR", "Failed to decode bitmap from bytes", null)
                                return
                            }
                            val rgbaMat = Mat()
                            Utils.bitmapToMat(bitmap, rgbaMat)
                            grayMat = Mat()
                            Imgproc.cvtColor(rgbaMat, grayMat, Imgproc.COLOR_RGBA2GRAY)
                            rgbaMat.release()
                        }

                        // Apply sensor rotation if requested (e.g. 90 deg for portrait on Android)
                        if (rotationDegrees == 90) {
                            val rotated = Mat()
                            org.opencv.core.Core.rotate(grayMat, rotated, org.opencv.core.Core.ROTATE_90_CLOCKWISE)
                            grayMat.release()
                            grayMat = rotated
                        } else if (rotationDegrees == 180) {
                            val rotated = Mat()
                            org.opencv.core.Core.rotate(grayMat, rotated, org.opencv.core.Core.ROTATE_180)
                            grayMat.release()
                            grayMat = rotated
                        } else if (rotationDegrees == 270) {
                            val rotated = Mat()
                            org.opencv.core.Core.rotate(grayMat, rotated, org.opencv.core.Core.ROTATE_90_COUNTERCLOCKWISE)
                            grayMat.release()
                            grayMat = rotated
                        }

                        // Scale processing resolution to ~640px for fast feature detection
                        var procMat = grayMat
                        var scaleFactor = 1.0
                        if (grayMat.cols() > 640) {
                            scaleFactor = 640.0 / grayMat.cols().toDouble()
                            val targetHeight = (grayMat.rows().toDouble() * scaleFactor).toInt()
                            procMat = Mat()
                            Imgproc.resize(grayMat, procMat, org.opencv.core.Size(640.0, targetHeight.toDouble()))
                        }

                        // Compute Laplacian variance (sharpness) and mean brightness to detect blur & dim lighting
                        val blurScore = measureBlurVariance(procMat)
                        val isBlurred = blurScore < 18.0

                        val brightMean = MatOfDouble()
                        val brightStd = MatOfDouble()
                        org.opencv.core.Core.meanStdDev(procMat, brightMean, brightStd)
                        val meanBrightness = if (brightMean.rows() > 0) brightMean.get(0, 0)[0] else 128.0
                        brightMean.release()
                        brightStd.release()

                        val keypoints = MatOfKeyPoint()
                        val descriptors = Mat()
                        orbDetector!!.detectAndCompute(procMat, Mat(), keypoints, descriptors)

                        // Under uneven/dim stairwell lighting, recover local contrast with CLAHE when crisp
                        if (!isBlurred && keypoints.toArray().size < 80 && (meanBrightness < 75.0 || meanBrightness > 200.0)) {
                            val clahe = Imgproc.createCLAHE(2.0, org.opencv.core.Size(8.0, 8.0))
                            val enhancedMat = Mat()
                            clahe.apply(procMat, enhancedMat)
                            val enhancedKp = MatOfKeyPoint()
                            val enhancedDesc = Mat()
                            orbDetector!!.detectAndCompute(enhancedMat, Mat(), enhancedKp, enhancedDesc)
                            if (enhancedKp.toArray().size > keypoints.toArray().size) {
                                keypoints.fromArray(*enhancedKp.toArray())
                                enhancedDesc.copyTo(descriptors)
                            }
                            enhancedMat.release()
                            enhancedKp.release()
                            enhancedDesc.release()
                        }

                        val kpList = mutableListOf<Map<String, Any>>()
                        val kpArray = keypoints.toArray()
                        val invScale = 1.0 / scaleFactor
                        for (i in 0 until kpArray.size) {
                            val kp = kpArray[i]
                            kpList.add(
                                mapOf(
                                    "x" to kp.pt.x * invScale,
                                    "y" to kp.pt.y * invScale,
                                    "size" to kp.size.toDouble() * invScale,
                                    "angle" to kp.angle.toDouble(),
                                    "response" to kp.response.toDouble()
                                )
                            )
                        }

                        // Flatten descriptors to byte array
                        val descBytes: ByteArray
                        val rows = descriptors.rows()
                        val cols = descriptors.cols()
                        if (rows > 0 && cols > 0) {
                            descBytes = ByteArray(rows * cols)
                            descriptors.get(0, 0, descBytes)
                        } else {
                            descBytes = ByteArray(0)
                        }

                        if (procMat != grayMat) {
                            procMat.release()
                        }
                        grayMat.release()
                        descriptors.release()
                        keypoints.release()

                        result.success(
                            mapOf(
                                "keypointsCount" to kpArray.size,
                                "sampleKeypoints" to kpList,
                                "descriptorRows" to rows,
                                "descriptorCols" to cols,
                                "descriptorBytes" to descBytes,
                                "isBlurred" to isBlurred,
                                "blurScore" to blurScore,
                                "meanBrightness" to meanBrightness
                            )
                        )
                    } catch (e: Exception) {
                        result.error("OPENCV_ERROR", e.message, null)
                    }
                }

                "matchDescriptors" -> {
                    if (!isOpencvReady || matcher == null) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val queryDescBytes = call.argument<ByteArray>("queryDescriptors")
                        val queryRows = call.argument<Int>("queryRows") ?: 0
                        val queryCols = call.argument<Int>("queryCols") ?: 32

                        val trainDescBytes = call.argument<ByteArray>("trainDescriptors")
                        val trainRows = call.argument<Int>("trainRows") ?: 0
                        val trainCols = call.argument<Int>("trainCols") ?: 32

                        if (queryDescBytes == null || trainDescBytes == null || queryRows == 0 || trainRows == 0) {
                            result.success(
                                mapOf(
                                    "goodMatches" to 0,
                                    "totalMatches" to 0,
                                    "confidence" to 0.0,
                                    "isMatched" to false
                                )
                            )
                            return
                        }

                        val queryMat = Mat(queryRows, queryCols, CvType.CV_8U)
                        queryMat.put(0, 0, queryDescBytes)

                        val trainMat = Mat(trainRows, trainCols, CvType.CV_8U)
                        trainMat.put(0, 0, trainDescBytes)

                        val matches = ArrayList<MatOfDMatch>()
                        // KNN match with k=2 for Lowe's ratio test
                        matcher!!.knnMatch(queryMat, trainMat, matches, 2)

                        var goodMatchesCount = 0
                        for (matchList in matches) {
                            val dMatchArray = matchList.toArray()
                            if (dMatchArray.size >= 2) {
                                val m1 = dMatchArray[0]
                                val m2 = dMatchArray[1]
                                // Lowe's ratio test: distance < 0.75 * second best
                                if (m1.distance < 0.75f * m2.distance) {
                                    goodMatchesCount++
                                }
                            } else if (dMatchArray.size == 1 && dMatchArray[0].distance < 50.0f) {
                                goodMatchesCount++
                            }
                        }

                        val minRequired = minOf(queryRows, trainRows)
                        val confidence = if (minRequired > 0) {
                            (goodMatchesCount.toDouble() / minRequired.toDouble() * 3.0).coerceIn(0.0, 1.0)
                        } else {
                            0.0
                        }

                        queryMat.release()
                        trainMat.release()

                        result.success(
                            mapOf(
                                "goodMatches" to goodMatchesCount,
                                "totalMatches" to matches.size,
                                "confidence" to confidence,
                                "isMatched" to (goodMatchesCount >= 8 && confidence >= 0.25)
                            )
                        )
                    } catch (e: Exception) {
                        result.error("MATCH_ERROR", e.message, null)
                    }
                }

                "registerLandmarks" -> {
                    if (!isOpencvReady) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }
                    try {
                        val landmarks = call.argument<List<Map<String, Any>>>("landmarks") ?: emptyList()
                        clearCachedLandmarks()
                        var registered = 0
                        for (item in landmarks) {
                            val id = item["id"] as? String ?: continue
                            val descBytes = item["trainDescriptors"] as? ByteArray ?: continue
                            val rows = item["trainRows"] as? Int ?: 0
                            val cols = item["trainCols"] as? Int ?: 32
                            if (rows <= 0 || cols <= 0 || descBytes.size < rows * cols) continue
                            val mat = Mat(rows, cols, CvType.CV_8U)
                            mat.put(0, 0, descBytes)
                            @Suppress("UNCHECKED_CAST")
                            val pts = item["trainPoints"] as? List<Double>
                            landmarkDescriptorCache[id] = CachedTrainLandmark(mat, rows, cols, pts)
                            registered++
                        }
                        result.success(mapOf("registeredCount" to registered))
                    } catch (e: Exception) {
                        result.error("REGISTER_LANDMARKS_ERROR", e.message, null)
                    }
                }

                "matchRegisteredLandmarks" -> {
                    if (!isOpencvReady || matcher == null) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }
                    try {
                        val t0 = System.nanoTime()
                        val queryDescBytes = call.argument<ByteArray>("queryDescriptors")
                        val queryRows = call.argument<Int>("queryRows") ?: 0
                        val queryCols = call.argument<Int>("queryCols") ?: 32
                        val rawQueryPts = call.argument<List<Double>>("queryPoints")
                        val candidateIds = call.argument<List<String>>("candidateIds") ?: emptyList()

                        if (queryDescBytes == null || queryRows <= 0 || candidateIds.isEmpty()) {
                            result.success(mapOf("results" to emptyList<Map<String, Any>>(), "matchMs" to 0))
                            return
                        }

                        val queryMat = Mat(queryRows, queryCols, CvType.CV_8U)
                        queryMat.put(0, 0, queryDescBytes)

                        val hits = mutableListOf<Map<String, Any>>()
                        var missingCacheCount = 0
                        for (id in candidateIds) {
                            val cached = landmarkDescriptorCache[id]
                            if (cached == null) {
                                missingCacheCount++
                                continue
                            }
                            if (cached.cols != queryCols) continue
                            val res = runDescriptorMatchWithRansac(
                                queryMat = queryMat,
                                queryRows = queryRows,
                                trainMat = cached.trainMat,
                                trainRows = cached.rows,
                                rawQueryPts = rawQueryPts,
                                rawTrainPts = cached.points
                            )
                            val good = (res["goodMatches"] as? Int) ?: 0
                            if (good >= 8) {
                                hits.add(res + ("id" to id))
                            }
                        }

                        queryMat.release()
                        val matchMs = ((System.nanoTime() - t0) / 1_000_000L).toInt()
                        result.success(
                            mapOf(
                                "results" to hits,
                                "matchMs" to matchMs,
                                "cacheIncomplete" to (missingCacheCount > 0),
                                "missingCacheCount" to missingCacheCount
                            )
                        )
                    } catch (e: Exception) {
                        result.error("BATCH_MATCH_ERROR", e.message, null)
                    }
                }

                "matchDescriptorsWithRansac" -> {
                    if (!isOpencvReady || matcher == null) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val queryDescBytes = call.argument<ByteArray>("queryDescriptors")
                        val queryRows = call.argument<Int>("queryRows") ?: 0
                        val queryCols = call.argument<Int>("queryCols") ?: 32

                        val trainDescBytes = call.argument<ByteArray>("trainDescriptors")
                        val trainRows = call.argument<Int>("trainRows") ?: 0
                        val trainCols = call.argument<Int>("trainCols") ?: 32

                        val rawQueryPts = call.argument<List<Double>>("queryPoints")
                        val rawTrainPts = call.argument<List<Double>>("trainPoints")

                        if (queryDescBytes == null || trainDescBytes == null || queryRows == 0 || trainRows == 0) {
                            result.success(
                                mapOf(
                                    "goodMatches" to 0,
                                    "totalMatches" to 0,
                                    "inliers" to 0,
                                    "inlierRatio" to 0.0,
                                    "confidence" to 0.0,
                                    "isMatched" to false,
                                    "meanReprojectionError" to 999.0
                                )
                            )
                            return
                        }

                        val queryMat = Mat(queryRows, queryCols, CvType.CV_8U)
                        queryMat.put(0, 0, queryDescBytes)

                        val trainMat = Mat(trainRows, trainCols, CvType.CV_8U)
                        trainMat.put(0, 0, trainDescBytes)

                        val resMap = runDescriptorMatchWithRansac(
                            queryMat = queryMat,
                            queryRows = queryRows,
                            trainMat = trainMat,
                            trainRows = trainRows,
                            rawQueryPts = rawQueryPts,
                            rawTrainPts = rawTrainPts
                        )

                        queryMat.release()
                        trainMat.release()

                        result.success(resMap)
                    } catch (e: Exception) {
                        result.error("MATCH_RANSAC_ERROR", e.message, null)
                    }
                }

                "estimateCameraMotion" -> {
                    if (!isOpencvReady || orbDetector == null || matcher == null) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val prevBytes = call.argument<ByteArray>("prevFrameBytes")
                        val currBytes = call.argument<ByteArray>("currFrameBytes")

                        if (prevBytes == null || currBytes == null) {
                            result.error("INVALID_ARGS", "Frames cannot be null", null)
                            return
                        }

                        val rotationDegrees = call.argument<Int>("rotationDegrees") ?: 0
                        val isYuv = call.argument<Boolean>("isYuv") ?: false
                        val width = call.argument<Int>("width") ?: 0
                        val height = call.argument<Int>("height") ?: 0
                        val bytesPerRow = call.argument<Int>("bytesPerRow") ?: width

                        var prevGray: Mat
                        var currGray: Mat

                        if (isYuv && width > 0 && height > 0) {
                            prevGray = yuvPlaneToGrayMat(prevBytes, width, height, bytesPerRow)
                            currGray = yuvPlaneToGrayMat(currBytes, width, height, bytesPerRow)
                        } else {
                            val prevBmp = BitmapFactory.decodeByteArray(prevBytes, 0, prevBytes.size)
                            val currBmp = BitmapFactory.decodeByteArray(currBytes, 0, currBytes.size)

                            if (prevBmp == null || currBmp == null) {
                                result.error("DECODE_ERROR", "Could not decode frames", null)
                                return
                            }

                            val prevMat = Mat()
                            val currMat = Mat()
                            Utils.bitmapToMat(prevBmp, prevMat)
                            Utils.bitmapToMat(currBmp, currMat)

                            prevGray = Mat()
                            currGray = Mat()
                            Imgproc.cvtColor(prevMat, prevGray, Imgproc.COLOR_RGBA2GRAY)
                            Imgproc.cvtColor(currMat, currGray, Imgproc.COLOR_RGBA2GRAY)

                            prevMat.release()
                            currMat.release()
                        }

                        // Apply sensor rotation if requested
                        if (rotationDegrees == 90) {
                            val r1 = Mat()
                            val r2 = Mat()
                            org.opencv.core.Core.rotate(prevGray, r1, org.opencv.core.Core.ROTATE_90_CLOCKWISE)
                            org.opencv.core.Core.rotate(currGray, r2, org.opencv.core.Core.ROTATE_90_CLOCKWISE)
                            prevGray.release()
                            currGray.release()
                            prevGray = r1
                            currGray = r2
                        } else if (rotationDegrees == 180) {
                            val r1 = Mat()
                            val r2 = Mat()
                            org.opencv.core.Core.rotate(prevGray, r1, org.opencv.core.Core.ROTATE_180)
                            org.opencv.core.Core.rotate(currGray, r2, org.opencv.core.Core.ROTATE_180)
                            prevGray.release()
                            currGray.release()
                            prevGray = r1
                            currGray = r2
                        } else if (rotationDegrees == 270) {
                            val r1 = Mat()
                            val r2 = Mat()
                            org.opencv.core.Core.rotate(prevGray, r1, org.opencv.core.Core.ROTATE_90_COUNTERCLOCKWISE)
                            org.opencv.core.Core.rotate(currGray, r2, org.opencv.core.Core.ROTATE_90_COUNTERCLOCKWISE)
                            prevGray.release()
                            currGray.release()
                            prevGray = r1
                            currGray = r2
                        }

                        var motionScale = 1.0
                        var pGray = prevGray
                        var cGray = currGray
                        if (prevGray.cols() > 640) {
                            motionScale = 640.0 / prevGray.cols().toDouble()
                            val tH = (prevGray.rows().toDouble() * motionScale).toInt()
                            pGray = Mat()
                            cGray = Mat()
                            Imgproc.resize(prevGray, pGray, org.opencv.core.Size(640.0, tH.toDouble()))
                            Imgproc.resize(currGray, cGray, org.opencv.core.Size(640.0, tH.toDouble()))
                        }

                        val blurScore = measureBlurVariance(cGray)
                        val isBlurred = blurScore < 18.0

                        var dx = 0.0
                        var dy = 0.0
                        var dTheta = 0.0
                        var scale = 1.0
                        var inliers = 0
                        var trackingState = if (isBlurred) "blurred" else "lost"

                        val kp1 = MatOfKeyPoint()
                        val desc1 = Mat()
                        val kp2 = MatOfKeyPoint()
                        val desc2 = Mat()

                        if (!isBlurred) {
                            orbDetector!!.detectAndCompute(pGray, Mat(), kp1, desc1)
                            orbDetector!!.detectAndCompute(cGray, Mat(), kp2, desc2)
                        }

                        if (!isBlurred && desc1.rows() > 8 && desc2.rows() > 8) {
                            val matches = ArrayList<MatOfDMatch>()
                            matcher!!.knnMatch(desc1, desc2, matches, 2)

                            val kp1Array = kp1.toArray()
                            val kp2Array = kp2.toArray()

                            val pts1List = mutableListOf<Point>()
                            val pts2List = mutableListOf<Point>()

                            for (matchList in matches) {
                                val arr = matchList.toArray()
                                if (arr.size >= 2 && arr[0].distance < 0.75f * arr[1].distance) {
                                    val m = arr[0]
                                    if (m.queryIdx < kp1Array.size && m.trainIdx < kp2Array.size) {
                                        pts1List.add(kp1Array[m.queryIdx].pt)
                                        pts2List.add(kp2Array[m.trainIdx].pt)
                                    }
                                }
                            }

                            if (pts1List.size >= 6) {
                                val pts1Mat = MatOfPoint2f()
                                val pts2Mat = MatOfPoint2f()
                                pts1Mat.fromList(pts1List)
                                pts2Mat.fromList(pts2List)

                                val inlierMask = MatOfByte()
                                val affine = Calib3d.estimateAffinePartial2D(
                                    pts1Mat,
                                    pts2Mat,
                                    inlierMask,
                                    Calib3d.RANSAC,
                                    3.0
                                )

                                if (affine != null && !affine.empty()) {
                                    val maskBytes = inlierMask.toArray()
                                    for (b in maskBytes) {
                                        if (b.toInt() == 1) inliers++
                                    }

                                    val a11 = affine.get(0, 0)[0]
                                    val a21 = affine.get(1, 0)[0]
                                    val candidateDx = affine.get(0, 2)[0] / motionScale
                                    val candidateDy = affine.get(1, 2)[0] / motionScale
                                    val candidateScale = sqrt(a11 * a11 + a21 * a21)
                                    val candidateTheta = atan2(a21, a11)
                                    val dispMag = sqrt(candidateDx * candidateDx + candidateDy * candidateDy)

                                    affine.release()

                                    // Reject geometrically implausible scale/jump outliers from sudden camera shake
                                    if (candidateScale in 0.88..1.12 &&
                                        dispMag <= 90.0 &&
                                        kotlin.math.abs(candidateTheta) <= 0.45) {
                                        dx = candidateDx
                                        dy = candidateDy
                                        scale = candidateScale
                                        dTheta = candidateTheta
                                    } else {
                                        inliers = 0
                                    }
                                } else {
                                    // Never fall back to raw unverified displacement when RANSAC affine estimation fails
                                    inliers = 0
                                }

                                pts1Mat.release()
                                pts2Mat.release()
                                inlierMask.release()

                                if (inliers >= 15) {
                                    trackingState = "good"
                                } else if (inliers >= 6) {
                                    trackingState = "weak"
                                } else {
                                    trackingState = "lost"
                                }
                            }
                        }

                        if (pGray != prevGray) {
                            pGray.release()
                            cGray.release()
                        }
                        prevGray.release()
                        currGray.release()
                        desc1.release()
                        desc2.release()
                        kp1.release()
                        kp2.release()

                        result.success(
                            mapOf(
                                "dx" to dx,
                                "dy" to dy,
                                "dTheta" to dTheta,
                                "scale" to scale,
                                "inliers" to inliers,
                                "trackingState" to trackingState,
                                "isBlurred" to isBlurred,
                                "blurScore" to blurScore
                            )
                        )
                    } catch (e: Exception) {
                        result.error("VO_ERROR", e.message, null)
                    }
                }

                "getCameraIntrinsics" -> {
                    try {
                        val streamWidth = call.argument<Int>("streamWidth") ?: 320
                        val streamHeight = call.argument<Int>("streamHeight") ?: 240
                        val cameraManager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager

                        var targetCameraId: String? = null
                        var targetChars: CameraCharacteristics? = null

                        if (cameraManager != null) {
                            for (id in cameraManager.cameraIdList) {
                                val chars = cameraManager.getCameraCharacteristics(id)
                                val facing = chars.get(CameraCharacteristics.LENS_FACING)
                                if (facing == CameraCharacteristics.LENS_FACING_BACK) {
                                    targetCameraId = id
                                    targetChars = chars
                                    break
                                }
                            }
                            if (targetChars == null && cameraManager.cameraIdList.isNotEmpty()) {
                                targetCameraId = cameraManager.cameraIdList[0]
                                targetChars = cameraManager.getCameraCharacteristics(targetCameraId)
                            }
                        }

                        if (targetChars != null) {
                            val intrinsicCalib = targetChars.get(CameraCharacteristics.LENS_INTRINSIC_CALIBRATION)
                            val lensDistortion = targetChars.get(CameraCharacteristics.LENS_DISTORTION)
                            val physicalSize = targetChars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                            val pixelArraySize = targetChars.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
                            val focalLengths = targetChars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                            val sensorOrientation = targetChars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90

                            val sensorWidthMm = physicalSize?.width?.toDouble() ?: 0.0
                            val sensorHeightMm = physicalSize?.height?.toDouble() ?: 0.0
                            val focalLengthMm = if (focalLengths != null && focalLengths.isNotEmpty()) focalLengths[0].toDouble() else 0.0

                            var fx: Double
                            var fy: Double
                            var cx: Double
                            var cy: Double
                            var k1 = 0.0
                            var k2 = 0.0
                            var p1 = 0.0
                            var p2 = 0.0
                            var k3 = 0.0
                            var sourceStr: String
                            var confidenceStr: String

                            if (intrinsicCalib != null && intrinsicCalib.size >= 4 && pixelArraySize != null && pixelArraySize.width > 0 && pixelArraySize.height > 0) {
                                val sensorW = pixelArraySize.width.toDouble()
                                val sensorH = pixelArraySize.height.toDouble()
                                val scaleX = streamWidth.toDouble() / sensorW
                                val scaleY = streamHeight.toDouble() / sensorH

                                fx = intrinsicCalib[0].toDouble() * scaleX
                                fy = intrinsicCalib[1].toDouble() * scaleY
                                cx = intrinsicCalib[2].toDouble() * scaleX
                                cy = intrinsicCalib[3].toDouble() * scaleY

                                sourceStr = "deviceReported"
                                confidenceStr = "high"
                            } else if (sensorWidthMm > 0.0 && sensorHeightMm > 0.0 && focalLengthMm > 0.0) {
                                fx = (focalLengthMm / sensorWidthMm) * streamWidth.toDouble()
                                fy = (focalLengthMm / sensorHeightMm) * streamHeight.toDouble()
                                cx = streamWidth.toDouble() / 2.0
                                cy = streamHeight.toDouble() / 2.0

                                sourceStr = "fovDerived"
                                confidenceStr = "approximate"
                            } else {
                                val hfovRad = 68.0 * Math.PI / 180.0
                                fx = (streamWidth.toDouble() / 2.0) / Math.tan(hfovRad / 2.0)
                                fy = fx
                                cx = streamWidth.toDouble() / 2.0
                                cy = streamHeight.toDouble() / 2.0

                                sourceStr = "approximateDefault"
                                confidenceStr = "approximate"
                            }

                            if (lensDistortion != null && lensDistortion.size >= 5) {
                                k1 = lensDistortion[0].toDouble()
                                k2 = lensDistortion[1].toDouble()
                                k3 = lensDistortion[2].toDouble()
                                p1 = lensDistortion[3].toDouble()
                                p2 = lensDistortion[4].toDouble()
                            }

                            result.success(
                                mapOf(
                                    "fx" to fx,
                                    "fy" to fy,
                                    "cx" to cx,
                                    "cy" to cy,
                                    "k1" to k1,
                                    "k2" to k2,
                                    "p1" to p1,
                                    "p2" to p2,
                                    "k3" to k3,
                                    "imageWidth" to streamWidth,
                                    "imageHeight" to streamHeight,
                                    "source" to sourceStr,
                                    "confidence" to confidenceStr,
                                    "sensorPhysicalWidthMm" to sensorWidthMm,
                                    "sensorPhysicalHeightMm" to sensorHeightMm,
                                    "focalLengthMm" to focalLengthMm,
                                    "sensorOrientationDeg" to sensorOrientation,
                                    "cameraId" to (targetCameraId ?: "unknown")
                                )
                            )
                        } else {
                            val hfovRad = 68.0 * Math.PI / 180.0
                            val fx = (streamWidth.toDouble() / 2.0) / Math.tan(hfovRad / 2.0)
                            result.success(
                                mapOf(
                                    "fx" to fx,
                                    "fy" to fx,
                                    "cx" to streamWidth.toDouble() / 2.0,
                                    "cy" to streamHeight.toDouble() / 2.0,
                                    "k1" to 0.0,
                                    "k2" to 0.0,
                                    "p1" to 0.0,
                                    "p2" to 0.0,
                                    "k3" to 0.0,
                                    "imageWidth" to streamWidth,
                                    "imageHeight" to streamHeight,
                                    "source" to "approximateDefault",
                                    "confidence" to "approximate",
                                    "sensorOrientationDeg" to 90
                                )
                            )
                        }
                    } catch (e: Exception) {
                        result.error("CALIB_ERROR", e.message, null)
                    }
                }

                "undistortPoints" -> {
                    if (!isOpencvReady) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val rawPoints = call.argument<List<Double>>("points")
                        val fx = call.argument<Double>("fx") ?: 0.0
                        val fy = call.argument<Double>("fy") ?: 0.0
                        val cx = call.argument<Double>("cx") ?: 0.0
                        val cy = call.argument<Double>("cy") ?: 0.0
                        val k1 = call.argument<Double>("k1") ?: 0.0
                        val k2 = call.argument<Double>("k2") ?: 0.0
                        val p1 = call.argument<Double>("p1") ?: 0.0
                        val p2 = call.argument<Double>("p2") ?: 0.0
                        val k3 = call.argument<Double>("k3") ?: 0.0
                        val returnNormalized = call.argument<Boolean>("returnNormalized") ?: true

                        if (rawPoints == null || rawPoints.isEmpty() || fx <= 0.0 || fy <= 0.0) {
                            result.success(emptyList<Double>())
                            return
                        }

                        val ptsList = mutableListOf<Point>()
                        for (i in 0 until rawPoints.size step 2) {
                            if (i + 1 < rawPoints.size) {
                                ptsList.add(Point(rawPoints[i], rawPoints[i + 1]))
                            }
                        }

                        val srcMat = MatOfPoint2f()
                        srcMat.fromList(ptsList)
                        val dstMat = MatOfPoint2f()

                        val kMat = Mat(3, 3, CvType.CV_64F)
                        kMat.put(0, 0, fx, 0.0, cx, 0.0, fy, cy, 0.0, 0.0, 1.0)

                        val distMat = Mat(1, 5, CvType.CV_64F)
                        distMat.put(0, 0, k1, k2, p1, p2, k3)

                        if (returnNormalized) {
                            Calib3d.undistortPoints(srcMat, dstMat, kMat, distMat)
                        } else {
                            Calib3d.undistortPoints(srcMat, dstMat, kMat, distMat, Mat(), kMat)
                        }

                        val dstArr = dstMat.toArray()
                        val resultList = mutableListOf<Double>()
                        for (pt in dstArr) {
                            resultList.add(pt.x)
                            resultList.add(pt.y)
                        }

                        srcMat.release()
                        dstMat.release()
                        kMat.release()
                        distMat.release()

                        result.success(resultList)
                    } catch (e: Exception) {
                        result.error("UNDISTORT_ERROR", e.message, null)
                    }
                }

                "estimateRelativePose" -> {
                    if (!isOpencvReady) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val rawPoints1 = call.argument<List<Double>>("points1")
                        val rawPoints2 = call.argument<List<Double>>("points2")
                        val prevFrameBytes = call.argument<ByteArray>("prevFrameBytes")
                        val currFrameBytes = call.argument<ByteArray>("currFrameBytes")

                        val fx = call.argument<Double>("fx") ?: 0.0
                        val fy = call.argument<Double>("fy") ?: 0.0
                        val cx = call.argument<Double>("cx") ?: 0.0
                        val cy = call.argument<Double>("cy") ?: 0.0
                        val k1 = call.argument<Double>("k1") ?: 0.0
                        val k2 = call.argument<Double>("k2") ?: 0.0
                        val p1 = call.argument<Double>("p1") ?: 0.0
                        val p2 = call.argument<Double>("p2") ?: 0.0
                        val k3 = call.argument<Double>("k3") ?: 0.0

                        val ransacProb = call.argument<Double>("ransacProb") ?: 0.999
                        val ransacThreshold = call.argument<Double>("ransacThreshold") ?: 1.0
                        val minCorrespondences = call.argument<Int>("minCorrespondences") ?: 10
                        val minInliers = call.argument<Int>("minInliers") ?: 8
                        val minInlierRatio = call.argument<Double>("minInlierRatio") ?: 0.35
                        val minParallaxPx = call.argument<Double>("minParallaxPx") ?: 1.5
                        val minPositiveDepthRatio = call.argument<Double>("minPositiveDepthRatio") ?: 0.70

                        val sourceStr = call.argument<String>("source") ?: "approximateDefault"
                        val confStr = call.argument<String>("confidence") ?: "approximate"

                        if (fx <= 0.0 || fy <= 0.0 || cx <= 0.0 || cy <= 0.0) {
                            result.success(
                                mapOf(
                                    "status" to "invalidIntrinsics",
                                    "statusMessage" to "Invalid camera calibration intrinsics (fx=$fx, fy=$fy, cx=$cx, cy=$cy)",
                                    "isValid" to false
                                )
                            )
                            return
                        }

                        val pts1List = mutableListOf<Point>()
                        val pts2List = mutableListOf<Point>()

                        if (rawPoints1 != null && rawPoints2 != null && rawPoints1.isNotEmpty() && rawPoints2.isNotEmpty()) {
                            val limit = minOf(rawPoints1.size, rawPoints2.size)
                            for (i in 0 until limit step 2) {
                                if (i + 1 < limit) {
                                    pts1List.add(Point(rawPoints1[i], rawPoints1[i + 1]))
                                    pts2List.add(Point(rawPoints2[i], rawPoints2[i + 1]))
                                }
                            }
                        } else if (prevFrameBytes != null && currFrameBytes != null && orbDetector != null && matcher != null) {
                            val isYuv = call.argument<Boolean>("isYuv") ?: false
                            val width = call.argument<Int>("width") ?: 0
                            val height = call.argument<Int>("height") ?: 0

                            val prevGray: Mat
                            val currGray: Mat
                            if (isYuv && width > 0 && height > 0) {
                                val yPrev = Mat(height, width, CvType.CV_8UC1)
                                yPrev.put(0, 0, prevFrameBytes, 0, width * height)
                                prevGray = yPrev

                                val yCurr = Mat(height, width, CvType.CV_8UC1)
                                yCurr.put(0, 0, currFrameBytes, 0, width * height)
                                currGray = yCurr
                            } else {
                                val b1 = BitmapFactory.decodeByteArray(prevFrameBytes, 0, prevFrameBytes.size)
                                val b2 = BitmapFactory.decodeByteArray(currFrameBytes, 0, currFrameBytes.size)
                                if (b1 == null || b2 == null) {
                                    result.success(
                                        mapOf(
                                            "status" to "insufficientMatches",
                                            "statusMessage" to "Failed to decode frame bytes",
                                            "isValid" to false
                                        )
                                    )
                                    return
                                }
                                val m1 = Mat()
                                val m2 = Mat()
                                Utils.bitmapToMat(b1, m1)
                                Utils.bitmapToMat(b2, m2)
                                prevGray = Mat()
                                currGray = Mat()
                                Imgproc.cvtColor(m1, prevGray, Imgproc.COLOR_RGBA2GRAY)
                                Imgproc.cvtColor(m2, currGray, Imgproc.COLOR_RGBA2GRAY)
                                m1.release()
                                m2.release()
                                b1.recycle()
                                b2.recycle()
                            }

                            val kp1 = MatOfKeyPoint()
                            val kp2 = MatOfKeyPoint()
                            val desc1 = Mat()
                            val desc2 = Mat()

                            orbDetector!!.detectAndCompute(prevGray, Mat(), kp1, desc1)
                            orbDetector!!.detectAndCompute(currGray, Mat(), kp2, desc2)

                            if (!desc1.empty() && !desc2.empty() && desc1.rows() >= 8 && desc2.rows() >= 8) {
                                val matches = ArrayList<MatOfDMatch>()
                                matcher!!.knnMatch(desc1, desc2, matches, 2)
                                val kp1Arr = kp1.toArray()
                                val kp2Arr = kp2.toArray()

                                for (mList in matches) {
                                    val arr = mList.toArray()
                                    if (arr.size >= 2 && arr[0].distance < 0.75f * arr[1].distance) {
                                        val m = arr[0]
                                        if (m.queryIdx < kp1Arr.size && m.trainIdx < kp2Arr.size) {
                                            pts1List.add(kp1Arr[m.queryIdx].pt)
                                            pts2List.add(kp2Arr[m.trainIdx].pt)
                                        }
                                    }
                                }
                            }

                            prevGray.release()
                            currGray.release()
                            kp1.release()
                            kp2.release()
                            desc1.release()
                            desc2.release()
                        }

                        val totalCount = pts1List.size
                        if (totalCount < minCorrespondences) {
                            result.success(
                                mapOf(
                                    "status" to "insufficientMatches",
                                    "statusMessage" to "Insufficient correspondences: $totalCount found, minimum $minCorrespondences required for epipolar geometry",
                                    "totalCorrespondences" to totalCount,
                                    "inliersCount" to 0,
                                    "isValid" to false,
                                    "intrinsicsSource" to sourceStr,
                                    "intrinsicsConfidence" to confStr
                                )
                            )
                            return
                        }

                        // Parallax calculation
                        val parallaxList = mutableListOf<Double>()
                        var sumDist = 0.0
                        for (i in pts1List.indices) {
                            val dx = pts2List[i].x - pts1List[i].x
                            val dy = pts2List[i].y - pts1List[i].y
                            val dist = sqrt(dx * dx + dy * dy)
                            parallaxList.add(dist)
                            sumDist += dist
                        }
                        parallaxList.sort()
                        val medianParallax = parallaxList[totalCount / 2]
                        val meanParallax = sumDist / totalCount

                        if (medianParallax < minParallaxPx) {
                            result.success(
                                mapOf(
                                    "status" to "lowParallax",
                                    "statusMessage" to "Insufficient baseline parallax: median=${"%.2f".format(medianParallax)} px < ${minParallaxPx} px threshold. Pure rotation or stationary camera.",
                                    "totalCorrespondences" to totalCount,
                                    "averageParallaxPx" to meanParallax,
                                    "isValid" to false,
                                    "intrinsicsSource" to sourceStr,
                                    "intrinsicsConfidence" to confStr
                                )
                            )
                            return
                        }

                        val pts1Mat = MatOfPoint2f()
                        val pts2Mat = MatOfPoint2f()
                        pts1Mat.fromList(pts1List)
                        pts2Mat.fromList(pts2List)

                        val cameraMatrix = Mat(3, 3, CvType.CV_64F)
                        cameraMatrix.put(0, 0,
                            fx, 0.0, cx,
                            0.0, fy, cy,
                            0.0, 0.0, 1.0
                        )

                        val mask = Mat()
                        val E = Calib3d.findEssentialMat(
                            pts1Mat,
                            pts2Mat,
                            cameraMatrix,
                            Calib3d.RANSAC,
                            ransacProb,
                            ransacThreshold,
                            1000,
                            mask
                        )

                        if (E == null || E.empty() || E.rows() != 3 || E.cols() != 3) {
                            pts1Mat.release()
                            pts2Mat.release()
                            cameraMatrix.release()
                            mask.release()
                            if (E != null) E.release()

                            result.success(
                                mapOf(
                                    "status" to "essentialMatFailed",
                                    "statusMessage" to "Calib3d.findEssentialMat returned empty or degenerate matrix",
                                    "totalCorrespondences" to totalCount,
                                    "isValid" to false,
                                    "intrinsicsSource" to sourceStr,
                                    "intrinsicsConfidence" to confStr
                                )
                            )
                            return
                        }

                        val R = Mat()
                        val t = Mat()
                        val inliersPassingCheirality = Calib3d.recoverPose(
                            E,
                            pts1Mat,
                            pts2Mat,
                            cameraMatrix,
                            R,
                            t,
                            mask
                        )

                        val inlierRatio = inliersPassingCheirality.toDouble() / totalCount.toDouble()

                        if (inliersPassingCheirality < minInliers || inlierRatio < minInlierRatio) {
                            pts1Mat.release()
                            pts2Mat.release()
                            cameraMatrix.release()
                            mask.release()
                            E.release()
                            R.release()
                            t.release()

                            result.success(
                                mapOf(
                                    "status" to "insufficientInliers",
                                    "statusMessage" to "RANSAC inlier verification failed: $inliersPassingCheirality inliers < $minInliers required",
                                    "inliersCount" to inliersPassingCheirality,
                                    "totalCorrespondences" to totalCount,
                                    "inlierRatio" to inlierRatio,
                                    "isValid" to false,
                                    "intrinsicsSource" to sourceStr,
                                    "intrinsicsConfidence" to confStr
                                )
                            )
                            return
                        }

                        // Triangulate inlier points to verify positive depth explicitly
                        val inlierPts1 = mutableListOf<Point>()
                        val inlierPts2 = mutableListOf<Point>()
                        val maskArray = ByteArray(mask.rows() * mask.cols())
                        mask.get(0, 0, maskArray)

                        for (i in pts1List.indices) {
                            if (i < maskArray.size && maskArray[i].toInt() != 0) {
                                inlierPts1.add(pts1List[i])
                                inlierPts2.add(pts2List[i])
                            }
                        }

                        var positiveDepthCount = 0
                        var positiveDepthRatio = 0.0

                        if (inlierPts1.size >= 4) {
                            val inlierMat1 = MatOfPoint2f()
                            val inlierMat2 = MatOfPoint2f()
                            inlierMat1.fromList(inlierPts1)
                            inlierMat2.fromList(inlierPts2)

                            val p1Mat = Mat(3, 4, CvType.CV_64F)
                            p1Mat.put(0, 0,
                                fx, 0.0, cx, 0.0,
                                0.0, fy, cy, 0.0,
                                0.0, 0.0, 1.0, 0.0
                            )

                            val rData = DoubleArray(9)
                            R.get(0, 0, rData)
                            val tData = DoubleArray(3)
                            t.get(0, 0, tData)

                            // P2 = K * [R | t]
                            val p2Mat = Mat(3, 4, CvType.CV_64F)
                            val r00 = rData[0]; val r01 = rData[1]; val r02 = rData[2]
                            val r10 = rData[3]; val r11 = rData[4]; val r12 = rData[5]
                            val r20 = rData[6]; val r21 = rData[7]; val r22 = rData[8]
                            val tx = tData[0]; val ty = tData[1]; val tz = tData[2]

                            p2Mat.put(0, 0,
                                fx * r00 + cx * r20, fx * r01 + cx * r21, fx * r02 + cx * r22, fx * tx + cx * tz,
                                fy * r10 + cy * r20, fy * r11 + cy * r21, fy * r12 + cy * r22, fy * ty + cy * tz,
                                r20, r21, r22, tz
                            )

                            val points4D = Mat()
                            Calib3d.triangulatePoints(p1Mat, p2Mat, inlierMat1, inlierMat2, points4D)

                            val numPts = points4D.cols()
                            for (i in 0 until numPts) {
                                val w = points4D.get(3, i)[0]
                                if (Math.abs(w) > 1e-7) {
                                    val z1 = points4D.get(2, i)[0] / w
                                    val x = points4D.get(0, i)[0] / w
                                    val y = points4D.get(1, i)[0] / w
                                    val z2 = r20 * x + r21 * y + r22 * z1 + tz
                                    if (z1 > 1e-4 && z2 > 1e-4) {
                                        positiveDepthCount++
                                    }
                                }
                            }

                            positiveDepthRatio = if (numPts > 0) positiveDepthCount.toDouble() / numPts.toDouble() else 0.0

                            inlierMat1.release()
                            inlierMat2.release()
                            p1Mat.release()
                            p2Mat.release()
                            points4D.release()
                        } else {
                            positiveDepthCount = inliersPassingCheirality
                            positiveDepthRatio = 1.0
                        }

                        if (positiveDepthRatio < minPositiveDepthRatio) {
                            pts1Mat.release()
                            pts2Mat.release()
                            cameraMatrix.release()
                            mask.release()
                            E.release()
                            R.release()
                            t.release()

                            result.success(
                                mapOf(
                                    "status" to "cheiralityFailed",
                                    "statusMessage" to "Cheirality validation failed: only ${"%.1f".format(positiveDepthRatio * 100)}% points have positive depth",
                                    "positiveDepthRatio" to positiveDepthRatio,
                                    "inliersCount" to inliersPassingCheirality,
                                    "totalCorrespondences" to totalCount,
                                    "isValid" to false,
                                    "intrinsicsSource" to sourceStr,
                                    "intrinsicsConfidence" to confStr
                                )
                            )
                            return
                        }

                        // Normalize translation vector to unit norm (||t|| = 1.0)
                        val rawT = DoubleArray(3)
                        t.get(0, 0, rawT)
                        val tNorm = sqrt(rawT[0] * rawT[0] + rawT[1] * rawT[1] + rawT[2] * rawT[2])
                        val unitT = if (tNorm > 1e-9) {
                            listOf(rawT[0] / tNorm, rawT[1] / tNorm, rawT[2] / tNorm)
                        } else {
                            listOf(0.0, 0.0, 1.0)
                        }

                        // Rotation Matrix to List<List<Double>>
                        val rArr = DoubleArray(9)
                        R.get(0, 0, rArr)
                        val rotMatrixList = listOf(
                            listOf(rArr[0], rArr[1], rArr[2]),
                            listOf(rArr[3], rArr[4], rArr[5]),
                            listOf(rArr[6], rArr[7], rArr[8])
                        )

                        // Compute Euler Angles in degrees (Camera coords: +Z forward, +Y down, +X right)
                        val r00 = rArr[0]; val r02 = rArr[2]
                        val r10 = rArr[3]; val r12 = rArr[5]
                        val r22 = rArr[8]
                        val yaw = Math.atan2(r02, r22) * 180.0 / Math.PI
                        val pitch = Math.atan2(-r12, Math.sqrt(r02 * r02 + r22 * r22)) * 180.0 / Math.PI
                        val roll = Math.atan2(r10, r00) * 180.0 / Math.PI

                        // Angular parallax across inliers using viewing rays aligned to Camera 2 frame
                        // r1 rotated into Camera 2 coordinates: r1_c2 = R * [xn1, yn1, 1.0]^T
                        val r01 = rArr[1]
                        val r11 = rArr[4]
                        val r20 = rArr[6]; val r21 = rArr[7]
                        var sumAngularParallax = 0.0
                        for (i in inlierPts1.indices) {
                            val xn1 = (inlierPts1[i].x - cx) / fx
                            val yn1 = (inlierPts1[i].y - cy) / fy
                            val xn2 = (inlierPts2[i].x - cx) / fx
                            val yn2 = (inlierPts2[i].y - cy) / fy
                            val r1x = r00 * xn1 + r01 * yn1 + r02
                            val r1y = r10 * xn1 + r11 * yn1 + r12
                            val r1z = r20 * xn1 + r21 * yn1 + r22
                            val dot = r1x * xn2 + r1y * yn2 + r1z * 1.0
                            val len1 = sqrt(r1x * r1x + r1y * r1y + r1z * r1z)
                            val len2 = sqrt(xn2 * xn2 + yn2 * yn2 + 1.0)
                            val cosA = (dot / (len1 * len2)).coerceIn(-1.0, 1.0)
                            sumAngularParallax += Math.acos(cosA) * 180.0 / Math.PI
                        }
                        val avgAngularParallax = if (inlierPts1.isNotEmpty()) sumAngularParallax / inlierPts1.size else 0.0

                        pts1Mat.release()
                        pts2Mat.release()
                        cameraMatrix.release()
                        mask.release()
                        E.release()
                        R.release()
                        t.release()

                        result.success(
                            mapOf(
                                "status" to "success",
                                "statusMessage" to "Relative pose recovered via Calib3d.findEssentialMat (5-point Nister RANSAC) and Calib3d.recoverPose",
                                "algorithm" to "OpenCV-5pt-Nister-RANSAC",
                                "isValid" to true,
                                "rotationMatrix" to rotMatrixList,
                                "translationUnitVector" to unitT,
                                "rollDeg" to roll,
                                "pitchDeg" to pitch,
                                "yawDeg" to yaw,
                                "inliersCount" to inliersPassingCheirality,
                                "totalCorrespondences" to totalCount,
                                "inlierRatio" to inlierRatio,
                                "averageParallaxPx" to meanParallax,
                                "averageParallaxDeg" to avgAngularParallax,
                                "triangulatedPointsCount" to inlierPts1.size,
                                "positiveDepthRatio" to positiveDepthRatio,
                                "isUnitScaleOnly" to true,
                                "scaleNotice" to "Monocular camera translation has unknown unit scale (||t|| = 1.0) and requires scale alignment (Milestone 4) before metric coordinates can be computed.",
                                "intrinsicsSource" to sourceStr,
                                "intrinsicsConfidence" to confStr
                            )
                        )
                    } catch (e: Exception) {
                        result.error("RELATIVE_POSE_ERROR", e.message, null)
                    }
                }

                "trackCameraPnP" -> {
                    if (!isOpencvReady) {
                        result.error("OPENCV_UNAVAILABLE", "OpenCV not initialized", null)
                        return
                    }

                    try {
                        val startTime = System.currentTimeMillis()
                        val rawObjectPoints = call.argument<List<Double>>("objectPoints")
                        val rawImagePoints = call.argument<List<Double>>("imagePoints")

                        val fx = call.argument<Double>("fx") ?: 0.0
                        val fy = call.argument<Double>("fy") ?: 0.0
                        val cx = call.argument<Double>("cx") ?: 0.0
                        val cy = call.argument<Double>("cy") ?: 0.0
                        val k1 = call.argument<Double>("k1") ?: 0.0
                        val k2 = call.argument<Double>("k2") ?: 0.0
                        val p1 = call.argument<Double>("p1") ?: 0.0
                        val p2 = call.argument<Double>("p2") ?: 0.0
                        val k3 = call.argument<Double>("k3") ?: 0.0

                        val ransacThreshold = call.argument<Double>("ransacThreshold") ?: 3.0
                        val iterationsCount = call.argument<Int>("iterationsCount") ?: 150
                        val confidence = call.argument<Double>("confidence") ?: 0.99
                        val minInliers = call.argument<Int>("minInliers") ?: 8
                        val activeMapPointsCount = call.argument<Int>("activeMapPointsCount") ?: 0

                        if (rawObjectPoints == null || rawImagePoints == null ||
                            rawObjectPoints.size < 18 || rawImagePoints.size < 12) {
                            result.success(
                                mapOf(
                                    "status" to "lost",
                                    "statusMessage" to "Insufficient 3D-2D points passed to PnP (minimum 6 required)",
                                    "isValid" to false,
                                    "totalCorrespondences" to (rawImagePoints?.size ?: 0) / 2,
                                    "inliersCount" to 0
                                )
                            )
                            return
                        }

                        val n = minOf(rawObjectPoints.size / 3, rawImagePoints.size / 2)
                        val objPointsList = mutableListOf<Point3>()
                        val imgPointsList = mutableListOf<Point>()

                        for (i in 0 until n) {
                            objPointsList.add(Point3(rawObjectPoints[i * 3], rawObjectPoints[i * 3 + 1], rawObjectPoints[i * 3 + 2]))
                            imgPointsList.add(Point(rawImagePoints[i * 2], rawImagePoints[i * 2 + 1]))
                        }

                        val objMat = MatOfPoint3f()
                        objMat.fromList(objPointsList)

                        val imgMat = MatOfPoint2f()
                        imgMat.fromList(imgPointsList)

                        val cameraMatrix = Mat(3, 3, CvType.CV_64F)
                        cameraMatrix.put(0, 0,
                            fx, 0.0, cx,
                            0.0, fy, cy,
                            0.0, 0.0, 1.0
                        )

                        val distCoeffs = MatOfDouble(k1, k2, p1, p2, k3)

                        val rvec = Mat()
                        val tvec = Mat()
                        val inliers = Mat()

                        val pnpSuccess = Calib3d.solvePnPRansac(
                            objMat,
                            imgMat,
                            cameraMatrix,
                            distCoeffs,
                            rvec,
                            tvec,
                            false,
                            iterationsCount,
                            ransacThreshold.toFloat(),
                            confidence,
                            inliers,
                            Calib3d.SOLVEPNP_EPNP
                        )

                        val inliersCount = inliers.rows()

                        if (!pnpSuccess || inliersCount < minInliers) {
                            objMat.release()
                            imgMat.release()
                            cameraMatrix.release()
                            distCoeffs.release()
                            rvec.release()
                            tvec.release()
                            inliers.release()

                            val elapsed = (System.currentTimeMillis() - startTime).toDouble()
                            result.success(
                                mapOf(
                                    "status" to "lost",
                                    "statusMessage" to "solvePnPRansac failed or found insufficient inliers ($inliersCount < $minInliers required)",
                                    "isValid" to false,
                                    "totalCorrespondences" to n,
                                    "inliersCount" to inliersCount,
                                    "activeMapPointsCount" to activeMapPointsCount,
                                    "processingTimeMs" to elapsed
                                )
                            )
                            return
                        }

                        // Extract inlier points for refinement
                        val inlierIndices = mutableListOf<Int>()
                        val inlierObjList = mutableListOf<Point3>()
                        val inlierImgList = mutableListOf<Point>()
                        for (r in 0 until inliers.rows()) {
                            val idx = inliers.get(r, 0)[0].toInt()
                            if (idx < n) {
                                inlierIndices.add(idx)
                                inlierObjList.add(objPointsList[idx])
                                inlierImgList.add(imgPointsList[idx])
                            }
                        }

                        if (inlierObjList.size >= 6) {
                            val inlierObjMat = MatOfPoint3f()
                            inlierObjMat.fromList(inlierObjList)
                            val inlierImgMat = MatOfPoint2f()
                            inlierImgMat.fromList(inlierImgList)

                            try {
                                Calib3d.solvePnPRefineLM(
                                    inlierObjMat,
                                    inlierImgMat,
                                    cameraMatrix,
                                    distCoeffs,
                                    rvec,
                                    tvec
                                )
                            } catch (e: Exception) {
                                // If LM refinement fails, retain robust RANSAC pose
                            }

                            inlierObjMat.release()
                            inlierImgMat.release()
                        }

                        // Convert rvec to rotation matrix R (World to Camera)
                        val R = Mat()
                        Calib3d.Rodrigues(rvec, R)

                        val rArr = DoubleArray(9)
                        R.get(0, 0, rArr)
                        val tArr = DoubleArray(3)
                        tvec.get(0, 0, tArr)

                        // rCw
                        val rCwList = listOf(
                            listOf(rArr[0], rArr[1], rArr[2]),
                            listOf(rArr[3], rArr[4], rArr[5]),
                            listOf(rArr[6], rArr[7], rArr[8])
                        )
                        val tCwList = listOf(tArr[0], tArr[1], tArr[2])

                        // rWc = R_cw^T, tWc = -R_cw^T * t_cw
                        val r00 = rArr[0]; val r01 = rArr[1]; val r02 = rArr[2]
                        val r10 = rArr[3]; val r11 = rArr[4]; val r12 = rArr[5]
                        val r20 = rArr[6]; val r21 = rArr[7]; val r22 = rArr[8]
                        val tx = tArr[0]; val ty = tArr[1]; val tz = tArr[2]

                        val rWcList = listOf(
                            listOf(r00, r10, r20),
                            listOf(r01, r11, r21),
                            listOf(r02, r12, r22)
                        )
                        val tWcList = listOf(
                            -(r00 * tx + r10 * ty + r20 * tz),
                            -(r01 * tx + r11 * ty + r21 * tz),
                            -(r02 * tx + r12 * ty + r22 * tz)
                        )

                        // Euler angles in degrees
                        val yaw = Math.atan2(r02, r22) * 180.0 / Math.PI
                        val pitch = Math.atan2(-r12, Math.sqrt(r02 * r02 + r22 * r22)) * 180.0 / Math.PI
                        val roll = Math.atan2(r10, r00) * 180.0 / Math.PI

                        // Compute reprojection error for inliers
                        val projectedPoints = MatOfPoint2f()
                        Calib3d.projectPoints(objMat, rvec, tvec, cameraMatrix, distCoeffs, projectedPoints)
                        val projArr = projectedPoints.toArray()

                        var sumReprojErr = 0.0
                        for (idx in inlierIndices) {
                            if (idx < projArr.size && idx < imgPointsList.size) {
                                val dx = projArr[idx].x - imgPointsList[idx].x
                                val dy = projArr[idx].y - imgPointsList[idx].y
                                sumReprojErr += sqrt(dx * dx + dy * dy)
                            }
                        }
                        val meanReprojErr = if (inlierIndices.isNotEmpty()) sumReprojErr / inlierIndices.size else 0.0

                        val elapsed = (System.currentTimeMillis() - startTime).toDouble()
                        val inlierRatio = inliersCount.toDouble() / n.toDouble()
                        val status = if (inliersCount >= 12) "tracking" else "degraded"

                        objMat.release()
                        imgMat.release()
                        cameraMatrix.release()
                        distCoeffs.release()
                        rvec.release()
                        tvec.release()
                        inliers.release()
                        projectedPoints.release()
                        R.release()

                        result.success(
                            mapOf(
                                "status" to status,
                                "statusMessage" to "solvePnPRansac 6-DoF pose tracked successfully ($inliersCount/$n inliers, err: ${"%.2f".format(meanReprojErr)} px)",
                                "isValid" to true,
                                "rCw" to rCwList,
                                "tCw" to tCwList,
                                "rWc" to rWcList,
                                "tWc" to tWcList,
                                "rollDeg" to roll,
                                "pitchDeg" to pitch,
                                "yawDeg" to yaw,
                                "inliersCount" to inliersCount,
                                "totalCorrespondences" to n,
                                "inlierRatio" to inlierRatio,
                                "meanReprojectionErrorPx" to meanReprojErr,
                                "inlierIndices" to inlierIndices,
                                "processingTimeMs" to elapsed,
                                "activeMapPointsCount" to activeMapPointsCount
                            )
                        )
                    } catch (e: Exception) {
                        result.error("PNP_TRACKING_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
    }
}
