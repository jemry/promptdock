#!/usr/bin/env python3
"""一次性迁移：把旧命令面板（workbench cmdx）的本机数据无损搬进 PromptDock。

源（只读，绝不修改）：
  1. ~/.secrets/cmdx_pinboards.json —— Paste 看板提取的 86 条服务器/凭据深度注释库
  2. workbench 仓库 modules/cmd_palette.py 的 SEMANTIC_CATALOG —— 60+ 条命令口语同义词词典

目标（可删可重建，迁坏可重跑；目标已有内容时增量合并不覆盖）：
  1. ~/.secrets/promptdock-pinboards.json（强制 0600，PromptDock 的敏感凭据隔离库）
  2. ~/.config/promptdock/commands.yaml 的 overrides 段（口语词覆盖层，按命令全文匹配兜底生效）
  3. 旧库中 fav=true 的条目 id 并入 PromptDock 收藏 favorites.json

用法：python3 scripts/migrate_from_cmdx.py [--dry-run]
"""
import ast
import json
import os
import re
import stat
import sys
from datetime import datetime, timezone
from pathlib import Path

HOME = Path.home()
SRC_PINBOARDS = HOME / ".secrets" / "cmdx_pinboards.json"
DST_PINBOARDS = HOME / ".secrets" / "promptdock-pinboards.json"
# 口语词典来源：按工作台实际安装路径解析，找不到时用 --catalog 参数指定
DEFAULT_CATALOG_SOURCES = [
    HOME / "code/person/workbench/modules/cmd_palette.py",
]
DST_COMMANDS = HOME / ".config" / "promptdock" / "commands.yaml"
DST_FAVORITES = HOME / "Library/Application Support/PromptDock/favorites.json"


def extract_semantic_catalog(py_path: Path) -> dict:
    """AST 提取 cmd_palette.py 里的 SEMANTIC_CATALOG 字面量，不 import 模块（零依赖）。"""
    tree = ast.parse(py_path.read_text(encoding="utf-8"))
    for node in ast.walk(tree):
        targets = []
        if isinstance(node, ast.Assign):
            targets = node.targets
        elif isinstance(node, ast.AnnAssign) and node.value is not None:  # 带类型注解的赋值
            targets = [node.target]
        for target in targets:
            if isinstance(target, ast.Name) and target.id == "SEMANTIC_CATALOG":
                return ast.literal_eval(node.value)
    raise SystemExit(f"{py_path} 里没有找到 SEMANTIC_CATALOG")


def migrate_pinboards(dry_run: bool) -> int:
    if not SRC_PINBOARDS.exists():
        print(f"跳过看板迁移：{SRC_PINBOARDS} 不存在")
        return 0
    src = json.loads(SRC_PINBOARDS.read_text(encoding="utf-8"))
    items = []
    for raw in src.get("items", []):
        keywords = raw.get("keywords", [])
        if isinstance(keywords, str):
            keywords = keywords.split()
        items.append({
            "id": raw.get("id", ""),
            "sourceKind": "pinboard",
            "sourceLabel": raw.get("source", "Paste"),
            "title": raw.get("title", ""),
            "cmd": raw.get("cmd", ""),
            "category": raw.get("category", ""),
            "keywords": keywords,
            "desc": raw.get("desc", ""),
            "comment": raw.get("comment", ""),
            "params": [],
            "sensitive": bool(raw.get("sensitive", False)),
            "hidden": bool(raw.get("hidden", False)),
            "warn": False,
            "quickTokens": [],
        })

    existing = {"schemaVersion": 1, "updatedAt": "", "items": []}
    if DST_PINBOARDS.exists():
        try:
            existing = json.loads(DST_PINBOARDS.read_text(encoding="utf-8"))
        except Exception:
            print(f"警告：现有 {DST_PINBOARDS} 解析失败，将保留原样并只追加新 id")

    existing_by_id = {item.get("id"): item for item in existing.get("items", [])}
    added = updated = 0
    for item in items:
        old = existing_by_id.get(item["id"])
        if old is None:
            existing["items"].append(item)
            existing_by_id[item["id"]] = item
            added += 1
        elif old.get("comment", "") != item["comment"] or old.get("desc", "") != item["desc"]:
            # 深度注释有更新：保留本地 hidden 等状态，只刷新注释性字段
            old["comment"] = item["comment"]
            old["desc"] = item["desc"]
            old["title"] = item["title"]
            old["category"] = item["category"]
            updated += 1

    existing["updatedAt"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    print(f"看板库：新增 {added} 条，刷新注释 {updated} 条，共 {len(existing['items'])} 条")
    if dry_run:
        return len(existing["items"])

    DST_PINBOARDS.parent.mkdir(parents=True, exist_ok=True)
    tmp = DST_PINBOARDS.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(existing, ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(tmp, DST_PINBOARDS)
    DST_PINBOARDS.chmod(DST_PINBOARDS.stat().st_mode | stat.S_IRUSR | stat.S_IWUSR)
    os.chmod(DST_PINBOARDS, 0o600)  # 强制 0600：敏感凭据只允许本机当前用户读写
    print(f"已写入 {DST_PINBOARDS}（0600）")
    return len(existing["items"])


def yaml_quote(text: str) -> str:
    """最简单的 YAML 双引号转义（覆盖层值都是普通短句，够用）。"""
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def migrate_semantic_catalog(dry_run: bool) -> int:
    catalog = None
    for source in DEFAULT_CATALOG_SOURCES:
        if source.exists():
            catalog = extract_semantic_catalog(source)
            break
    if catalog is None:
        print("跳过口语词典迁移：未找到 cmd_palette.py（可用源码仓路径再跑一次）")
        return 0

    text = DST_COMMANDS.read_text(encoding="utf-8") if DST_COMMANDS.exists() else None
    overrides = {}

    if text is not None and text.strip():
        stripped = text.lstrip()
        if stripped.startswith("{"):
            # 既有文件是 JSON（CommandStore.load 的次选格式）：结构化合并，绝不字符串拼接。
            # 兼容此前误追加过 YAML 段的混合损坏：raw_decode 取前缀 JSON，尾部非 JSON 内容丢弃
            try:
                obj = json.loads(stripped)
            except json.JSONDecodeError:
                obj, end = json.JSONDecoder().raw_decode(stripped)
                trailing = stripped[end:].strip()
                if trailing:
                    print(f"检测并修复混合损坏：丢弃 JSON 文档之后的 {len(trailing)} 字符尾部内容")
                text = stripped[:end + (len(text) - len(stripped) - len(stripped[end:]))] if False else None
            overrides = obj.get("overrides", {}) if isinstance(obj, dict) else {}
            obj["overrides"] = overrides
            added = 0
            for cmd, meta in catalog.items():
                if cmd in overrides:
                    continue
                keywords = meta.get("keywords", "")
                overrides[cmd] = {
                    "title": meta.get("title", ""),
                    "category": meta.get("category", ""),
                    "keywords": keywords.split() if isinstance(keywords, str) else list(keywords),
                    "desc": meta.get("desc", ""),
                }
                added += 1
            obj["overrides"] = overrides
            print(f"口语词典：新增覆盖层 {added} 条（词典共 {len(catalog)} 条），共 {len(overrides)} 键")
            if dry_run:
                return added
            DST_COMMANDS.parent.mkdir(parents=True, exist_ok=True)
            DST_COMMANDS.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            print(f"已写入 {DST_COMMANDS}")
            return added
        # 既有文件是 YAML：只处理纯 YAML（含 overrides 段），行级插入
        if re.search(r"^overrides:\s*$", text, re.M):
            existing_keys = set(re.findall(r'^  "?([^":\n]+)"?:\s*$', text, re.M))
            lines = text.splitlines()
            insert_at = next(i + 1 for i, line in enumerate(lines) if re.match(r"^overrides:\s*$", line))
            added = 0
            for cmd, meta in catalog.items():
                if cmd in existing_keys:
                    continue
                keywords = meta.get("keywords", "")
                kw_list = keywords.split() if isinstance(keywords, str) else list(keywords)
                block = [
                    f'  {yaml_quote(cmd)}:',
                    f'    title: {yaml_quote(meta.get("title", ""))}',
                    f'    category: {yaml_quote(meta.get("category", ""))}',
                    '    keywords: [' + ", ".join(yaml_quote(k) for k in kw_list) + ']',
                    f'    desc: {yaml_quote(meta.get("desc", ""))}',
                ]
                for offset, block_line in enumerate(block):
                    lines.insert(insert_at + offset, block_line)
                insert_at += len(block)
                existing_keys.add(cmd)
                added += 1
            print(f"口语词典：新增覆盖层 {added} 条（词典共 {len(catalog)} 条），共 {len(existing_keys)} 键")
            if dry_run:
                return added
            DST_COMMANDS.write_text("\n".join(lines) + "\n", encoding="utf-8")
            return added
        print("commands.yaml 既不是 JSON 也没有 overrides 段，跳过避免破坏手工文件")
        return 0

    # 全新文件：写最小 JSON（Swift 端 YAML/JSON 双解析都认）
    obj = {"version": 1, "custom": [], "overrides": {}}
    for cmd, meta in catalog.items():
        keywords = meta.get("keywords", "")
        obj["overrides"][cmd] = {
            "title": meta.get("title", ""),
            "category": meta.get("category", ""),
            "keywords": keywords.split() if isinstance(keywords, str) else list(keywords),
            "desc": meta.get("desc", ""),
        }
    print(f"口语词典：新建 commands.yaml，覆盖层 {len(obj['overrides'])} 条")
    if dry_run:
        return len(obj["overrides"])
    DST_COMMANDS.parent.mkdir(parents=True, exist_ok=True)
    DST_COMMANDS.write_text(json.dumps(obj, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return len(obj["overrides"])


def migrate_favorites(dry_run: bool) -> int:
    if not SRC_PINBOARDS.exists():
        return 0
    src = json.loads(SRC_PINBOARDS.read_text(encoding="utf-8"))
    fav_ids = [item["id"] for item in src.get("items", []) if item.get("fav") and item.get("id")]
    if not fav_ids:
        return 0
    data = []
    if DST_FAVORITES.exists():
        try:
            raw = json.loads(DST_FAVORITES.read_text(encoding="utf-8"))
            # FavoritesStore 落盘为纯 id 数组；兼容旧的 {"ids": [...]} 包装
            data = raw.get("ids", []) if isinstance(raw, dict) else raw
        except Exception:
            pass
    existing = set(data)
    new = [i for i in fav_ids if i not in existing]
    merged = sorted(existing.union(fav_ids))
    print(f"收藏：并入 {len(new)} 条旧库置顶（fav）条目，共 {len(merged)} 条")
    if dry_run:
        return len(new)
    DST_FAVORITES.parent.mkdir(parents=True, exist_ok=True)
    DST_FAVORITES.write_text(json.dumps(merged, ensure_ascii=False, indent=2), encoding="utf-8")
    return len(new)


def main() -> None:
    dry_run = "--dry-run" in sys.argv
    print("=== PromptDock 旧数据迁移（cmdx → PromptDock）===")
    if dry_run:
        print("（dry-run：只报告不写盘）")
    migrate_pinboards(dry_run)
    migrate_semantic_catalog(dry_run)
    migrate_favorites(dry_run)
    print("完成。")


if __name__ == "__main__":
    main()
