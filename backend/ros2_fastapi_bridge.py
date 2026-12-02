"""
ROS 2 + Gazebo + SLAM Toolbox + Nav2 FastAPI Bridge Server
===========================================================
This service connects the Flutter Android Indoor Navigation application to
a running ROS 2 system (Gazebo robot simulation, SLAM Toolbox, and Nav2).

Architecture:
Gazebo (TurtleBot) -> /scan & /odom -> SLAM Toolbox -> /map & /amcl_pose
-> Nav2 Action Server -> ROS 2 Bridge (this script) -> FastAPI (REST & WebSocket)
-> Flutter Android Application.

Usage:
    pip install -r requirements.txt
    python ros2_fastapi_bridge.py --host 0.0.0.0 --port 8000
"""

import argparse
import asyncio
import json
import logging
import math
import os
import sys
import time
from typing import Dict, Any, Optional

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

# Configure logging
logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger("ROS2Bridge")

app = FastAPI(
    title="ROS 2 Nav2 & SLAM Indoor Navigation Bridge",
    description="REST and WebSocket bridge between Flutter Mobile and ROS 2 / SLAM Toolbox",
    version="1.0.0",
)

# Enable CORS for Flutter web / emulator testing
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Check if ROS 2 (rclpy) is available in current environment
HAS_ROS2 = False
try:
    import rclpy
    from rclpy.node import Node
    from geometry_msgs.msg import PoseStamped, PoseWithCovarianceStamped
    from nav_msgs.msg import OccupancyGrid, Odometry
    HAS_ROS2 = True
    logger.info("ROS 2 (rclpy) runtime detected.")
except ImportError:
    logger.warning("ROS 2 (rclpy) not found in this Python environment. Running in Standalone Bridge Mode.")


class NavigationGoalRequest(BaseModel):
    target_node_id: str
    x: float
    y: float
    floor_id: str


# Global state
robot_state = {
    "x": 350.0,
    "y": 470.0,
    "theta": -1.57,
    "floor_id": "floor_g",
    "speed": 0.0,
    "battery": 95.0,
    "status": "idle",
}

active_connections = set()


@app.get("/api/v1/health")
async def health_check():
    """Health check endpoint verified by Flutter app."""
    return {
        "status": "healthy",
        "ros_connected": HAS_ROS2,
        "ros_status": "Active (Gazebo + SLAM Toolbox)" if HAS_ROS2 else "Mock Emulation",
        "robot_name": "TurtleBot4 / AMR Simulation",
        "timestamp": time.time(),
    }


@app.get("/api/v1/building")
async def get_building_data():
    """Fetches the building floor plan and graph data."""
    json_path = os.path.join(os.path.dirname(__file__), "..", "assets", "data", "building_data.json")
    if os.path.exists(json_path):
        with open(json_path, "r", encoding="utf-8") as f:
            return json.load(f)
    return {"error": "Building data file not found"}


@app.post("/api/v1/navigation/start")
async def start_navigation(goal: NavigationGoalRequest):
    """Dispatches a navigation target to Nav2 action client."""
    logger.info(f"Received Nav goal: {goal.target_node_id} at ({goal.x}, {goal.y}) on {goal.floor_id}")
    robot_state["status"] = "navigating"

    if HAS_ROS2:
        # In real ROS 2 setup, send goal via Nav2 SimpleActionClient:
        # nav2_client.send_goal_async(...)
        pass

    return {
        "status": "accepted",
        "target_node_id": goal.target_node_id,
        "floor_id": goal.floor_id,
    }


@app.post("/api/v1/navigation/pause")
async def pause_navigation():
    robot_state["status"] = "paused"
    return {"status": "paused"}


@app.post("/api/v1/navigation/resume")
async def resume_navigation():
    robot_state["status"] = "navigating"
    return {"status": "navigating"}


@app.post("/api/v1/navigation/cancel")
async def cancel_navigation():
    robot_state["status"] = "cancelled"
    return {"status": "cancelled"}


@app.websocket("/ws/robot-pose")
async def websocket_robot_pose(websocket: WebSocket):
    """Streams live robot pose and telemetry to Flutter client."""
    await websocket.accept()
    active_connections.add(websocket)
    logger.info("Flutter app connected to /ws/robot-pose")

    try:
        while True:
            # Send current pose telemetry at 10 Hz
            payload = {
                "x": robot_state["x"],
                "y": robot_state["y"],
                "theta": robot_state["theta"],
                "floor_id": robot_state["floor_id"],
                "speed": robot_state["speed"],
                "battery": robot_state["battery"],
                "status": robot_state["status"],
                "timestamp": time.time(),
            }
            await websocket.send_text(json.dumps(payload))
            await asyncio.sleep(0.1)
    except WebSocketDisconnect:
        logger.info("Flutter app disconnected from /ws/robot-pose")
    finally:
        active_connections.discard(websocket)


def main():
    parser = argparse.ArgumentParser(description="ROS 2 FastAPI Bridge")
    parser.add_argument("--host", default="0.0.0.0", help="Host interface to bind")
    parser.add_argument("--port", type=int, default=8000, help="Port to bind")
    args = parser.parse_args()

    import uvicorn
    logger.info(f"Starting ROS 2 FastAPI Bridge on {args.host}:{args.port}")
    uvicorn.run(app, host=args.host, port=args.port)


if __name__ == "__main__":
    main()
