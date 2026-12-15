#!/usr/bin/env python3
"""
Extreme multi-workflow stress & UI simulation for NotchFlow.

Spawns 6 concurrent workflows over Unix Domain Socket lasting ~50 seconds, covering:
- 6 concurrent workflows (tests 3 visible tabs + '+3' overflow drawer + pager dots)
- All statuses simultaneously: running, succeeded, failed, cancelled, skipped, pending
- 8-step scrollable pipeline + dynamic mid-run step injection (upsertSteps)
- High-frequency smooth progress streaming
- Long titles / subtitles for truncation & layout stress testing
"""
import json
import os
import socket
import threading
import time

SOCKET_PATH = os.environ.get(
    "NOTCHFLOW_SOCKET",
    os.path.expanduser("~/Library/Caches/NotchFlow/ipc.sock"),
)


class NotchClient:
    def __init__(self, path: str = SOCKET_PATH) -> None:
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.connect(path)
        self.lock = threading.Lock()

    def send(self, payload: dict) -> dict:
        line = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
        with self.lock:
            self.sock.sendall(line)
            buf = b""
            while b"\n" not in buf:
                chunk = self.sock.recv(2048)
                if not chunk:
                    break
                buf += chunk
            return json.loads(buf.decode("utf-8"))

    def close(self) -> None:
        self.sock.close()


def wf_quick_success() -> None:
    """Finishes in ~12s -> tests mixed completed + running state ('清已完成')."""
    c = NotchClient()
    wid = "sim-quick-cdn"
    try:
        c.send({
            "op": "start",
            "workflow": {
                "id": wid,
                "title": "CDN 边缘缓存刷新",
                "subtitle": "global-edge-280-pops",
                "icon": "bolt.fill",
                "accentColor": "#30D158",
                "steps": [
                    {"id": "auth", "title": "签发临时凭证", "weight": 1.0},
                    {"id": "purge", "title": "下发全球节点失效指令", "weight": 2.0},
                    {"id": "verify", "title": "边缘命中率抽检", "weight": 1.0},
                ],
            },
        })
        time.sleep(1.5)
        c.send({"op": "step", "workflowId": wid, "stepId": "auth", "status": "running", "progress": 0.6, "detail": "STS Token 签发中"})
        time.sleep(2.0)
        c.send({"op": "step", "workflowId": wid, "stepId": "auth", "status": "succeeded", "detail": "Token 有效 15m"})

        for i in range(1, 6):
            c.send({"op": "step", "workflowId": wid, "stepId": "purge", "status": "running", "progress": i / 5.0, "detail": f"已刷新 {i * 56}/280 POP"})
            time.sleep(1.2)
        c.send({"op": "step", "workflowId": wid, "stepId": "purge", "status": "succeeded", "detail": "280/280 节点确认"})

        c.send({"op": "step", "workflowId": wid, "stepId": "verify", "status": "running", "progress": 0.5, "detail": "探测东京/法兰克福/弗吉尼亚"})
        time.sleep(2.5)
        c.send({"op": "finish", "workflowId": wid, "message": "全球 CDN 缓存已全部生效"})
    finally:
        c.close()


def wf_failure_case() -> None:
    """Fails at step 3 around ~20s -> tests coral red neon, error detail, shake."""
    c = NotchClient()
    wid = "sim-db-migrate"
    try:
        time.sleep(0.6)
        c.send({
            "op": "start",
            "workflow": {
                "id": wid,
                "title": "核心账务库主从迁移",
                "subtitle": "pg16-cluster-prod -> sharded-v4",
                "icon": "externaldrive.fill.badge.timemachine",
                "accentColor": "#FF9F0A",
                "steps": [
                    {"id": "snap", "title": "创建一致性快照", "weight": 1.0},
                    {"id": "schema", "title": "预检 Schema 兼容性", "weight": 1.2},
                    {"id": "replay", "title": "增量 WAL 日志回放", "weight": 2.5},
                    {"id": "cutover", "title": "只读切换与流量割接", "weight": 1.3},
                ],
            },
        })
        time.sleep(1.8)
        c.send({"op": "step", "workflowId": wid, "stepId": "snap", "status": "running", "progress": 0.45, "detail": "快照 420 GB / 920 GB"})
        time.sleep(2.4)
        c.send({"op": "step", "workflowId": wid, "stepId": "snap", "status": "succeeded", "detail": "快照校验通过"})

        c.send({"op": "step", "workflowId": wid, "stepId": "schema", "status": "running", "progress": 0.5, "detail": "比对 148 张表索引"})
        time.sleep(3.0)
        c.send({"op": "step", "workflowId": wid, "stepId": "schema", "status": "succeeded", "detail": "无破坏性变更"})

        for i in range(1, 6):
            c.send({"op": "step", "workflowId": wid, "stepId": "replay", "status": "running", "progress": i * 0.13, "detail": f"延迟 {2400 - i * 210} ms · LSN 0/8A{i}F"})
            time.sleep(2.1)

        c.send({"op": "fail", "workflowId": wid, "message": "锁等待超时：ledger_entries 存在长事务阻塞"})
    finally:
        c.close()


def wf_cancelled_case() -> None:
    """Gets cancelled at ~26s -> tests amber cancelled state & skipped running step."""
    c = NotchClient()
    wid = "sim-video-render"
    try:
        time.sleep(1.2)
        c.send({
            "op": "start",
            "workflow": {
                "id": wid,
                "title": "4K HDR 视频批量转码",
                "subtitle": "Apple ProRes -> HEVC 10-bit",
                "icon": "film.stack.fill",
                "accentColor": "#BF5AF2",
                "steps": [
                    {"id": "probe", "title": "解析媒体轨道与色彩空间", "weight": 0.8},
                    {"id": "encode", "title": "VideoToolbox 硬件编码", "weight": 3.0},
                    {"id": "mux", "title": "封装 MP4 与音轨对齐", "weight": 1.0},
                    {"id": "upload", "title": "回传对象存储", "weight": 1.0},
                ],
            },
        })
        time.sleep(2.5)
        c.send({"op": "step", "workflowId": wid, "stepId": "probe", "status": "running", "progress": 0.6, "detail": "BT.2020 PQ · 60fps"})
        time.sleep(2.5)
        c.send({"op": "step", "workflowId": wid, "stepId": "probe", "status": "succeeded", "detail": "12 段素材就绪"})

        for i in range(1, 10):
            c.send({"op": "step", "workflowId": wid, "stepId": "encode", "status": "running", "progress": i * 0.07, "detail": f"第 {i}/18 帧组 · 4.2x 实时"})
            time.sleep(2.0)

        c.send({"op": "cancel", "workflowId": wid, "message": "用户手动中止：检测到外接电源断开"})
    finally:
        c.close()


def wf_long_8_step_scrollable() -> None:
    """8-step pipeline with dynamic upsertSteps + skipped step lasting ~52s."""
    c = NotchClient()
    wid = "sim-k8s-release"
    try:
        time.sleep(0.3)
        c.send({
            "op": "start",
            "workflow": {
                "id": wid,
                "title": "全链路生产发布流水线（8 阶段压测）",
                "subtitle": "release/2026.12.15 @ 9f4c2a8 · 3 集群",
                "icon": "shippingbox.fill",
                "accentColor": "#00C7FF",
                "steps": [
                    {"id": "lint", "title": "静态分析与依赖审计", "detail": "SwiftLint + CVE", "weight": 1.0},
                    {"id": "compile", "title": "多架构 Release 编译", "detail": "arm64 + x86_64", "weight": 2.0},
                    {"id": "unit", "title": "单元测试套件", "detail": "412 cases", "weight": 1.5},
                    {"id": "e2e", "title": "集成回归测试", "detail": "sandbox 环境", "weight": 2.0},
                    {"id": "legacy", "title": "旧版兼容层打包", "detail": "条件步骤", "weight": 0.8},
                    {"id": "sign", "title": "镜像签名与 SBOM 归档", "detail": "cosign + attest", "weight": 1.2},
                ],
            },
        })

        # Step 1: lint
        c.send({"op": "step", "workflowId": wid, "stepId": "lint", "status": "running", "progress": 0.4, "detail": "扫描 284 个源文件"})
        time.sleep(2.8)
        c.send({"op": "step", "workflowId": wid, "stepId": "lint", "status": "succeeded", "detail": "0 warnings · 0 CVEs"})

        # Step 2: compile
        for i in range(1, 6):
            c.send({"op": "step", "workflowId": wid, "stepId": "compile", "status": "running", "progress": i / 5.0, "detail": f"模块编译 {i * 20}% · 8 cores"})
            time.sleep(1.5)
        c.send({"op": "step", "workflowId": wid, "stepId": "compile", "status": "succeeded", "detail": "通用二进制 18.6 MB"})

        # Dynamically append 2 more steps mid-flight (now 8 steps -> triggers ScrollView!)
        c.send({
            "op": "upsertSteps",
            "workflowId": wid,
            "steps": [
                {"id": "canary", "title": "金丝雀 5% 流量灰度", "detail": "监控 P99 与错误率", "weight": 2.0},
                {"id": "full", "title": "全量 100% 流量切换", "detail": "ap-east / us-west / eu-central", "weight": 1.5},
            ],
        })

        # Step 3: unit
        for i in range(1, 5):
            c.send({"op": "step", "workflowId": wid, "stepId": "unit", "status": "running", "progress": i / 4.0, "detail": f"通过 {i * 103}/412"})
            time.sleep(1.6)
        c.send({"op": "step", "workflowId": wid, "stepId": "unit", "status": "succeeded", "detail": "412/412 全部通过"})

        # Step 4: e2e
        for i in range(1, 6):
            c.send({"op": "step", "workflowId": wid, "stepId": "e2e", "status": "running", "progress": i / 5.0, "detail": f"场景 {i}/5 · 延迟 38ms"})
            time.sleep(1.8)
        c.send({"op": "step", "workflowId": wid, "stepId": "e2e", "status": "succeeded", "detail": "全部 SLA 达标"})

        # Step 5: skipped
        c.send({"op": "step", "workflowId": wid, "stepId": "legacy", "status": "skipped", "detail": "已关闭 legacy flag"})
        time.sleep(1.2)

        # Step 6: sign
        c.send({"op": "step", "workflowId": wid, "stepId": "sign", "status": "running", "progress": 0.55, "detail": "生成 SPDX SBOM"})
        time.sleep(3.2)
        c.send({"op": "step", "workflowId": wid, "stepId": "sign", "status": "succeeded", "detail": "sha256:4e8b...91f0"})

        # Step 7: canary
        for i in range(1, 7):
            c.send({"op": "step", "workflowId": wid, "stepId": "canary", "status": "running", "progress": i / 6.0, "detail": f"灰度观测 {i * 10}s · 5xx 0.00%"})
            time.sleep(2.0)
        c.send({"op": "step", "workflowId": wid, "stepId": "canary", "status": "succeeded", "detail": "P99 41ms 正常"})

        # Step 8: full
        for i in range(1, 5):
            c.send({"op": "step", "workflowId": wid, "stepId": "full", "status": "running", "progress": i / 4.0, "detail": f"集群切换 {i * 25}%"})
            time.sleep(1.8)
        c.send({"op": "finish", "workflowId": wid, "message": "3 个区域全量上线完成"})
    finally:
        c.close()


def wf_high_freq_ml_training() -> None:
    """High-frequency smooth progress streaming over persistent socket (~46s)."""
    c = NotchClient()
    wid = "sim-ml-finetune"
    try:
        time.sleep(1.8)
        c.send({
            "op": "start",
            "workflow": {
                "id": wid,
                "title": "大模型 LoRA 微调与评测",
                "subtitle": "qwen3-14b-instruct · bf16 · rank=32",
                "icon": "brain.head.profile",
                "accentColor": "#5E5CE6",
                "steps": [
                    {"id": "data", "title": "加载与分片训练集", "weight": 0.8},
                    {"id": "train", "title": "梯度更新（120 steps）", "weight": 3.5},
                    {"id": "eval", "title": "验证集困惑度评估", "weight": 1.2},
                    {"id": "export", "title": "合并权重并量化 GGUF", "weight": 1.0},
                ],
            },
        })
        time.sleep(1.5)
        c.send({"op": "step", "workflowId": wid, "stepId": "data", "status": "running", "progress": 0.5, "detail": "tokenize 64k samples"})
        time.sleep(2.5)
        c.send({"op": "step", "workflowId": wid, "stepId": "data", "status": "succeeded", "detail": "8 shards loaded"})

        total_steps = 120
        for step in range(1, total_steps + 1):
            loss = max(0.72, 2.85 - 2.0 * (step / total_steps) ** 0.72)
            c.send({
                "op": "step",
                "workflowId": wid,
                "stepId": "train",
                "status": "running",
                "progress": step / total_steps,
                "detail": f"step {step}/{total_steps} · loss {loss:.3f} · 18.4 tok/s",
            })
            time.sleep(0.24)
        c.send({"op": "step", "workflowId": wid, "stepId": "train", "status": "succeeded", "detail": "final loss 0.724"})

        for i in range(1, 6):
            c.send({"op": "step", "workflowId": wid, "stepId": "eval", "status": "running", "progress": i / 5.0, "detail": f"eval batch {i}/5 · acc {84.2 + i * 1.1:.1f}%"})
            time.sleep(1.3)
        c.send({"op": "step", "workflowId": wid, "stepId": "eval", "status": "succeeded", "detail": "val acc 89.7% (+3.4%)"})

        c.send({"op": "step", "workflowId": wid, "stepId": "export", "status": "running", "progress": 0.5, "detail": "Q4_K_M 量化写入中"})
        time.sleep(3.5)
        c.send({"op": "finish", "workflowId": wid, "message": "模型 checkpoint-120 已导出"})
    finally:
        c.close()


def wf_overflow_long_title() -> None:
    """6th workflow with very long title/subtitle to stress overflow drawer & truncation (~38s)."""
    c = NotchClient()
    wid = "sim-audit-long"
    try:
        time.sleep(2.6)
        c.send({
            "op": "start",
            "workflow": {
                "id": wid,
                "title": "跨区域合规日志归档与端到端加密验签任务",
                "subtitle": "s3://audit-archive-2026-q4-encrypted-kms-key-rotation",
                "icon": "lock.shield.fill",
                "accentColor": "#32ADE6",
                "steps": [
                    {"id": "collect", "title": "汇聚多可用区审计日志", "weight": 1.2},
                    {"id": "encrypt", "title": "信封加密与密钥轮换", "weight": 1.5},
                    {"id": "seal", "title": "写入 WORM 不可变归档桶", "weight": 1.3},
                ],
            },
        })
        for step_id, label, steps_n in [
            ("collect", "拉取分片", 6),
            ("encrypt", "AES-256-GCM 封装", 6),
            ("seal", "校验 Merkle Root", 5),
        ]:
            for i in range(1, steps_n + 1):
                c.send({
                    "op": "step",
                    "workflowId": wid,
                    "stepId": step_id,
                    "status": "running",
                    "progress": i / steps_n,
                    "detail": f"{label} {i}/{steps_n}",
                })
                time.sleep(2.0)
            c.send({"op": "step", "workflowId": wid, "stepId": step_id, "status": "succeeded", "detail": f"{label} 完成"})

        c.send({"op": "finish", "workflowId": wid, "message": "合规归档已封存（保留 7 年）"})
    finally:
        c.close()


def main() -> None:
    print(f"Launching 6 extreme concurrent workflows against {SOCKET_PATH} (~55s)...", flush=True)
    threads = [
        threading.Thread(target=wf_long_8_step_scrollable, name="k8s-8steps"),
        threading.Thread(target=wf_quick_success, name="quick-cdn"),
        threading.Thread(target=wf_failure_case, name="db-fail"),
        threading.Thread(target=wf_cancelled_case, name="video-cancel"),
        threading.Thread(target=wf_high_freq_ml_training, name="ml-stream"),
        threading.Thread(target=wf_overflow_long_title, name="audit-long"),
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print("Extreme multi-workflow simulation finished. All final states remain persisted in NotchFlow.", flush=True)


if __name__ == "__main__":
    main()
