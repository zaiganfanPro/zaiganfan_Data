#!/usr/bin/env python3
"""vision_caption.py — 可选扩展：本地多模态看图描述/结构化识别服务（供 RenamePro 调用）。

加载本机 MLX 视觉大模型（默认 Qwen3.8-27B），对图片/视频帧生成：
  - 中文内容描述（caption 模式，用于「AI 深度描述」）
  - 结构化识别结果（structured 模式，用于批量识别主通道：主体/场景/标签/一句话描述）

用法（单次模式）：
    python3 vision_caption.py --image /path/to/img.jpg [--prompt "..."] [--max-tokens 160]
    python3 vision_caption.py --image /path/to/img.jpg --structured

用法（常驻服务模式，推荐，由 RenamePro 自动启动）：
    python3 vision_caption.py --serve
    逐行发送 JSON：
      {"image": "/path/to/img.jpg", "prompt": "可选提示词"}             → 返回 caption 描述
      {"image": "/path/to/img.jpg", "mode": "structured", "prompt": "..."} → 返回结构化识别

每行返回一条 JSON：
    {"ok": true, "caption": "..."}
    {"ok": true, "structured": {"subject": "主体", "scene": "场景", "labels": ["标签1", ...], "summary": "一句话描述"}}
    {"ok": false, "error": "..."}

环境变量：
    RENAMEPRO_VLM_MODEL  模型目录（默认 ~/models/mlx/mlx-community--Qwen3.8-27B-8bit）
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time

DEFAULT_MODEL = os.path.expanduser("~/models/mlx/mlx-community--Qwen3.8-27B-8bit")
MODEL_PATH = os.environ.get("RENAMEPRO_VLM_MODEL", DEFAULT_MODEL)

DEFAULT_PROMPT = (
    "请用一句简洁的中文描述这张图片/画面的主要内容，"
    "包括主体、场景、氛围。不要输出分析过程，直接给出描述。"
)

# 结构化识别提示词：要求模型输出严格 JSON（部分模型指令遵循较弱时由 build_structured 降级兜底）
STRUCTURED_PROMPT = (
    "请识别这张图片/画面的内容，并给出可用于分镜表的镜头信息。只输出一个 JSON 对象，不要输出任何其它文字、解释或 markdown。"
    "JSON 字段固定为：{\"subject\":\"主体名词\",\"scene\":\"场景名词\",\"category\":\"类型分类\",\"shot_size\":\"景别\",\"camera_movement\":\"运镜\",\"labels\":[\"标签\"],\"summary\":\"一句话描述\"}。"
    "示例：{\"subject\":\"猫\",\"scene\":\"室内\",\"category\":\"照片\",\"shot_size\":\"近景\",\"camera_movement\":\"固定\",\"labels\":[\"猫\",\"虎斑猫\",\"宠物\"],\"summary\":\"一只虎斑猫趴在门边\"}。"
    "subject 和 scene 各 2~6 个中文字；category 从以下词中选择最贴切的一个：照片、视频、截图、录屏、海报、封面、头像、图标、插画、设计稿、绘画、文档、表格、演示、发票、合同、会议、笔记、论文、说明书、音频、其它；"
    "shot_size 从以下词中选择一个：远景、全景、中景、近景、特写（按主体在画面中的大小判断）；"
    "camera_movement 从以下词中选择一个：固定、推、拉、摇、移、跟、升降、环绕（单帧无法判断时填 固定）；"
    "labels 给 3~6 个中文标签。"
)


def load_model():
    from mlx_vlm import load
    from mlx_vlm.utils import load_config
    t0 = time.time()
    model, processor = load(MODEL_PATH)
    config = load_config(MODEL_PATH)
    sys.stderr.write(f"[vision_caption] 模型加载完成，耗时 {time.time() - t0:.1f}s\n")
    sys.stderr.flush()
    return model, processor, config


# 大图缩放到长边不超过该像素后再送入模型，避免超高分辨率截图/全景图
# 预填充过长导致 Metal 命令缓冲区超时（Impacting Interactivity）
MAX_IMAGE_SIDE = 1280


def prepare_image(image_path):
    """长边超过 MAX_IMAGE_SIDE 时等比缩放并写入临时文件；返回 (可用路径, 需清理的临时路径或 None)。"""
    try:
        from PIL import Image
        with Image.open(image_path) as im:
            w, h = im.size
            if max(w, h) <= MAX_IMAGE_SIDE:
                return image_path, None
            scale = MAX_IMAGE_SIDE / float(max(w, h))
            nw, nh = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
            resized = im.convert("RGB").resize((nw, nh), Image.LANCZOS)
            import tempfile
            fd, tmp = tempfile.mkstemp(prefix="vlm_", suffix=".jpg")
            os.close(fd)
            resized.save(tmp, "JPEG", quality=92)
            return tmp, tmp
    except Exception:  # noqa: BLE001
        return image_path, None


def generate_text(model, processor, config, image_path, prompt, max_tokens):
    from mlx_vlm import apply_chat_template, generate
    pr = apply_chat_template(processor, config, prompt, num_images=1)
    use_path, tmp = prepare_image(image_path)
    try:
        out = generate(model, processor, pr, image=use_path,
                       max_tokens=max_tokens, temperature=0.0, verbose=False)
    finally:
        if tmp:
            try:
                os.remove(tmp)
            except OSError:
                pass
    text = getattr(out, "text", None) or str(out)
    return text.strip()


def parse_json_object(text):
    """从模型输出中稳健地提取 JSON 对象（去掉可能的 markdown 代码块或前后文字）。"""
    t = text.strip()
    # 去掉 ```json ... ``` 包裹
    if t.startswith("```"):
        t = t.strip("`")
        t = t.lstrip("json").strip()
    start = t.find("{")
    end = t.rfind("}")
    if start == -1 or end == -1 or end <= start:
        return None
    candidate = t[start:end + 1]
    try:
        obj = json.loads(candidate)
        return obj if isinstance(obj, dict) else None
    except Exception:  # noqa: BLE001
        return None


def clean_label(label):
    if not isinstance(label, str):
        return ""
    return label.strip().strip("，,。.")


def build_structured(model, processor, config, image_path, prompt, max_tokens):
    # 结构化模式必须保留 JSON 输出约束；自定义提示词只能作为「补充要求」追加，
    # 否则会退化成普通描述（模型返回纯文本，丢失景别/运镜/分类等字段）
    full_prompt = STRUCTURED_PROMPT
    extra = (prompt or "").strip()
    if extra and extra != STRUCTURED_PROMPT.strip():
        full_prompt = STRUCTURED_PROMPT + " 补充要求：" + extra
    text = generate_text(model, processor, config, image_path,
                         full_prompt, max_tokens=max_tokens or 400)
    obj = parse_json_object(text)
    if obj is None:
        # 模型未遵循 JSON 格式：把返回文字作为一句话描述兜底，主体/场景留空，标签从描述轻量提取
        summary = clean_label(text)
        return {
            "ok": True,
            "structured": {
                "subject": extract_subject(summary),
                "scene": "",
                "category": "",
                "shot_size": "",
                "camera_movement": "",
                "labels": extract_keywords(summary),
                "summary": summary,
            },
        }

    subject = clean_label(obj.get("subject", ""))
    scene = clean_label(obj.get("scene", ""))
    category = clean_label(obj.get("category", ""))
    # 兼容模型可能输出的中文字段名
    shot_size = clean_label(obj.get("shot_size", "") or obj.get("景别", ""))
    camera_movement = clean_label(obj.get("camera_movement", "") or obj.get("运镜", ""))
    raw_labels = obj.get("labels", [])
    labels = []
    if isinstance(raw_labels, list):
        for lb in raw_labels:
            s = clean_label(lb)
            if s and s not in labels:
                labels.append(s)

    summary = clean_label(obj.get("summary", ""))
    if not summary:
        summary = "、".join(labels) if labels else subject

    # subject 为空但 summary 有值时，从 summary 提取主体短语（弱 JSON 遵循模型的兜底）
    if not subject and summary:
        subject = extract_subject(summary)
    if subject and subject not in labels:
        labels.insert(0, subject)

    return {
        "ok": True,
        "structured": {
            "subject": subject,
            "scene": scene,
            "category": category,
            "shot_size": shot_size,
            "camera_movement": camera_movement,
            "labels": labels,
            "summary": summary,
        },
    }


# 常见中文名词关键词表：用于 JSON 降级时从描述中抽取主体/场景标签（尽力而为）
_COMMON_KEYWORDS = [
    "配线架", "网线", "机房", "网络", "布线", "服务器", "交换机", "路由器", "硬盘", "存储",
    "电脑", "笔记本", "显示器", "键盘", "鼠标", "相机", "镜头", "手机", "无人机",
    "人物", "男人", "女人", "男性", "女性", "儿童", "老人", "婴儿", "人群", "自拍",
    "猫", "狗", "鸟", "鱼", "马", "牛", "羊", "动物", "宠物", "虎斑猫", "小狗",
    "食物", "水果", "蔬菜", "蛋糕", "咖啡", "饮品", "海鲜", "刺身", "寿司", "披萨",
    "天空", "海边", "海滩", "海景", "山", "森林", "树木", "花", "草地", "日落", "夜景",
    "建筑", "楼房", "城市", "街道", "室内", "户外", "舞台", "办公室", "房间", "客厅",
    "汽车", "火车", "飞机", "船", "自行车", "摩托车", "交通", "道路", "桥梁",
    "海报", "宣传", "舞蹈", "表演", "艺术", "绘画", "文字", "文档", "图表", "屏幕",
    "鞋子", "靴", "衣物", "服饰", "帽子", "眼镜", "包", "首饰",
]


def extract_keywords(text):
    """从描述文字中提取命中的关键词作为标签（去重、保持出现顺序）。"""
    found = []
    for kw in _COMMON_KEYWORDS:
        if kw in text and kw not in found:
            found.append(kw)
    return found


def extract_subject(summary):
    """从一句话描述中提取简短主体短语作为 subject（截取首个标点前、去量词/介词前缀、限 16 字）。"""
    if not summary:
        return ""
    head = summary
    for sep in ["，", ",", "。", "、", ";", "；"]:
        if sep in head:
            head = head[:head.index(sep)]
            break
    # 去量词前缀
    for p in ["一位", "一名", "一个", "一只", "一幅", "一张", "一座", "一辆", "一台", "一把", "一群", "一片"]:
        if head.startswith(p):
            head = head[len(p):]
            break
    # 去介词/方位前缀（"在...上/里/中/下/前/后" 等伪主体）
    head = head.strip()
    for prefix in ["在"]:
        if head.startswith(prefix):
            head = head[len(prefix):]
            # 去掉尾部方位词（"上""里""中""内""下"）
            while head and head[-1] in "上里中内下前后":
                head = head[:-1]
            break
    head = head.strip()
    if len(head) > 16:
        head = head[:16]
    return head


def handle_request(model, processor, config, image_path, prompt, max_tokens, mode):
    if mode == "edit":
        try:
            from mlx_vlm import apply_chat_template, generate
            pr = apply_chat_template(processor, config, prompt, num_images=0)
            result = generate(model, processor, pr, max_tokens=768, temperature=0.0, verbose=False)
            return {"ok": True, "caption": result.text.strip()}
        except Exception as exc:
            return {"ok": False, "error": str(exc)}
    if not image_path or not os.path.exists(image_path):
        return {"ok": False, "error": f"图片不存在: {image_path}"}
    try:
        if mode == "structured":
            return build_structured(model, processor, config, image_path, prompt, max_tokens)
        result = generate_text(model, processor, config, image_path,
                               prompt or DEFAULT_PROMPT, max_tokens or 200)
        return {"ok": True, "caption": result}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": str(exc)}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", help="图片路径（单次模式）")
    ap.add_argument("--prompt", default=None, help="自定义提示词（默认：caption 模式用描述词，structured 模式用结构化词）")
    ap.add_argument("--max-tokens", type=int, default=None)
    ap.add_argument("--structured", action="store_true", help="输出结构化识别结果（单次模式）")
    ap.add_argument("--serve", action="store_true", help="常驻服务模式：从 stdin 逐行读取请求")
    args = ap.parse_args()

    if not os.path.isdir(MODEL_PATH):
        print(json.dumps({"ok": False, "error": f"模型目录不存在: {MODEL_PATH}"}, ensure_ascii=False), flush=True)
        return 2

    model, processor, config = load_model()

    if args.serve:
        for raw_line in sys.stdin:
            line = raw_line.strip()
            if not line:
                continue
            request_id = None
            image_path = line
            prompt = args.prompt
            max_tokens = args.max_tokens
            mode = "caption"
            if line.startswith("{"):
                try:
                    obj = json.loads(line)
                    request_id = obj.get("request_id")
                    image_path = obj.get("image", "")
                    prompt = obj.get("prompt") or args.prompt
                    mode = obj.get("mode", "caption")
                    if obj.get("max_tokens"):
                        max_tokens = int(obj["max_tokens"])
                except Exception:  # noqa: BLE001
                    pass
            response = handle_request(model, processor, config, image_path,
                                      prompt, max_tokens, mode)
            response["request_id"] = request_id
            response["mode"] = mode
            print(json.dumps(response, ensure_ascii=False), flush=True)
        return 0

    if not args.image:
        ap.error("需要 --image 或 --serve")
    mode = "structured" if args.structured else "caption"
    response = handle_request(model, processor, config, args.image,
                              args.prompt, args.max_tokens, mode)
    print(json.dumps(response, ensure_ascii=False), flush=True)
    return 0 if response.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
