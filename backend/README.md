# ROS 2, Gazebo, SLAM Toolbox & Nav2 Integration Guide

This directory contains the Python FastAPI bridge that connects the Flutter Android Indoor Navigation application to a ROS 2 autonomous mobile robotics stack.

---

## 1. Architecture Overview

```
 ┌──────────────────────┐         ┌────────────────────────┐
 │   Gazebo Simulator   │ ──/scan─▶│      SLAM Toolbox      │
 │ (Virtual AMR Robot)  │ ──/odom─▶│ (Mapping/Localization) │
 └──────────────────────┘         └───────────┬────────────┘
            ▲                                 │ /map, /amcl_pose
            │ /cmd_vel                        ▼
 ┌──────────┴───────────┐         ┌────────────────────────┐
 │      Nav2 Stack      │◀────────│ Multi-Floor Planner &  │
 │ (Global/Local Path)  │         │ FastAPI Bridge Server  │
 └──────────────────────┘         └───────────┬────────────┘
                                              │ REST + WebSockets
                                              ▼
                                  ┌────────────────────────┐
                                  │ Flutter Android Client │
                                  │  (Interactive 2D Map)  │
                                  └────────────────────────┘
```

---

## 2. Prerequisites (Robotics PC)

- **Operating System:** Ubuntu 22.04 LTS (Jammy)
- **ROS 2 Distribution:** ROS 2 Humble Hawksbill
- **Packages:**
  ```bash
  sudo apt update
  sudo apt install -y ros-humble-navigation2 \
                      ros-humble-nav2-bringup \
                      ros-humble-slam-toolbox \
                      ros-humble-turtlebot3-gazebo \
                      ros-humble-turtlebot3-teleop
  ```

---

## 3. Launching Gazebo & SLAM Toolbox

1. **Launch Gazebo Simulation:**
   ```bash
   export TURTLEBOT3_MODEL=waffle
   ros2 launch turtlebot3_gazebo turtlebot3_world.launch.py
   ```

2. **Launch SLAM Toolbox:**
   ```bash
   ros2 launch slam_toolbox online_async_launch.py
   ```

3. **Launch Nav2:**
   ```bash
   ros2 launch nav2_bringup navigation_launch.py use_sim_time:=True
   ```

---

## 4. Running the FastAPI Bridge

1. In this `backend` folder:
   ```bash
   pip install -r requirements.txt
   python ros2_fastapi_bridge.py --host 0.0.0.0 --port 8000
   ```

2. The server will host:
   - Health endpoint: `http://<YOUR_IP>:8000/api/v1/health`
   - Building data: `http://<YOUR_IP>:8000/api/v1/building`
   - Navigation goal dispatch: `POST http://<YOUR_IP>:8000/api/v1/navigation/start`
   - Real-time robot pose stream: `ws://<YOUR_IP>:8000/ws/robot-pose`

---

## 5. Connecting from the Android App

1. Ensure your Android phone and the ROS 2 PC are connected to the same Wi-Fi network.
2. Open the **Indoor Navigation & SLAM** app on the phone.
3. Tap the **Settings** icon (top right of Home Screen).
4. Enter the bridge URL: `http://<YOUR_ROBOTICS_PC_IP>:8000`.
5. Tap **Test Connection**. Once connected, the app switches from **Demo Mode** to **Connected to Robot**, streaming real-time robot localization coordinates directly to the 2D map!
