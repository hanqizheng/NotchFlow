#!/usr/bin/env python3
"""Minimal zero-dependency Python client pushing workflow progress over NotchFlow's Unix Domain Socket."""
import json
import os
import socket
import time

SOCKET_PATH = os.environ.get(
    "NOTCHFLOW_SOCKET",
    os.path.expanduser("~/Library/Caches/NotchFlow/ipc.sock"),
)


def send(sock: socket.socket, payload: dict) -> dict:
    sock.sendall((json.dumps(payload) + "\n").encode("utf-8"))
    buf = b""
    while b"\n" not in buf:
        chunk = sock.recv(1024)
        if not chunk:
            break
        buf += chunk
    return json.loads(buf.decode("utf-8"))


def main() -> None:
    wf_id = f"py-pipeline-{int(time.time())}"
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.connect(SOCKET_PATH)
        send(sock, {
            "op": "start",
            "workflow": {
                "id": wf_id,
                "title": "Python 数据分析流",
                "subtitle": "direct AF_UNIX socket",
                "icon": "waveform.path.ecg",
                "accentColor": "#00D2FF",
                "steps": [
                    {"id": "fetch", "title": "拉取数据", "weight": 1.0},
                    {"id": "compute", "title": "因子计算", "weight": 2.0},
                    {"id": "export", "title": "导出报告", "weight": 1.0},
                ],
            },
        })

        for step_id, details in [
            ("fetch", ["连接数据源...", "读取 120k 记录"]),
            ("compute", ["计算滚动回归...", "生成置信区间"]),
            ("export", ["渲染图表...", "写入本地文件"]),
        ]:
            for idx, text in enumerate(details, start=1):
                send(sock, {
                    "op": "step",
                    "workflowId": wf_id,
                    "stepId": step_id,
                    "status": "running",
                    "progress": idx / (len(details) + 0.4),
                    "detail": text,
                })
                time.sleep(0.55)
            send(sock, {
                "op": "step",
                "workflowId": wf_id,
                "stepId": step_id,
                "status": "succeeded",
                "progress": 1.0,
            })

        send(sock, {"op": "finish", "workflowId": wf_id, "message": "分析报告已就绪"})


if __name__ == "__main__":
    main()
