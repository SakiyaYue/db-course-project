"""Generate one independent, unedited response per question. No database access."""
import argparse
import datetime as dt
import getpass
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
from string import Template
import sys
import tomllib
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[3]
DOC = ROOT / "doc/阶段四/第14周"


def prompts(template_path=None):
    def read(name):
        return (DOC / name).read_text(encoding="utf-8-sig")

    def section(text, title):
        _, marker, rest = text.partition("## " + title + "\n")
        content = rest.split("\n## ", 1)[0].strip()
        if not marker or not content:
            raise ValueError(f"缺少章节或正文：{title}")
        return content

    template = (template_path or DOC / "prompt_v1.md").read_text(encoding="utf-8-sig")
    system = section(template, "系统提示")
    user = Template(section(template, "用户提示"))
    schema = section(read("schema_context.md"), "字段与关系")
    questions = re.findall(r"^\| (Q\d+) \| (.*?) \| (.*?) \|$", read("questions.md"), re.M)
    if [r[0] for r in questions] != [f"Q{i:02d}" for i in range(1, 16)]:
        raise ValueError("题号应为 Q01 至 Q15，按序且不重复")
    if schema.count("### dbo.") != 17 or "可手算的业务样例" in schema:
        raise ValueError("请检查数据库上下文的章节边界")
    for qid, role, question in questions:
        content = user.substitute(schema_context=schema, role=role, question=question,
                                  member_id="M001" if role == "会员" else "无")
        yield qid, [{"role": "system", "content": system}, {"role": "user", "content": content}]


def provider(source):
    if source == "deepseek":
        return ("https://api.deepseek.com", "deepseek-flash",
                os.getenv("DEEPSEEK_API_KEY", "").strip())
    if source == "env":
        return tuple(os.getenv(name, "").strip() for name in
                     ("TEXT2SQL_BASE_URL", "TEXT2SQL_MODEL", "TEXT2SQL_API_KEY"))
    config = Path(os.environ.get("CODEX_HOME", Path.home() / ".codex")) / "config.toml"
    settings = tomllib.loads(config.read_text(encoding="utf-8-sig"))
    current = settings["model_providers"][settings["model_provider"]]
    if current["wire_api"] != "responses":
        raise ValueError("请使用 Responses 接口")
    key = (os.environ[current["env_key"]] if current.get("env_key")
           else current["experimental_bearer_token"])
    return current["base_url"], settings["model"], key


def endpoint(base, api):
    if base.strip().lower().startswith("sk-"):
        raise ValueError("接口地址栏填入了 API Key。使用 DeepSeek 时请加 --source deepseek，"
                         "仅在提示输入 API Key 时粘贴密钥")
    url = urlsplit(base.strip().rstrip("/"))
    if (not url.hostname or url.username is not None or url.query or url.fragment or
            url.scheme != "https"):
        raise ValueError("请提供 HTTPS 接口地址，不要在地址中包含凭据或查询参数")
    suffix = {"chat": "/chat/completions", "responses": "/responses"}[api]
    if url.path.endswith(("/chat/completions", "/responses")):
        if not url.path.endswith(suffix):
            raise ValueError("完整接口地址与 --api 不一致")
        return url
    return url._replace(path=url.path + suffix)


def request(url, api, model, key, messages):
    if api == "chat":
        data = {"model": model, "messages": messages, "stream": False}
    else:
        data = {"model": model, "input": messages, "stream": True, "store": False}
    body = json.dumps(data, ensure_ascii=False).encode()
    conn = http.client.HTTPSConnection(url.hostname, url.port, timeout=150)
    try:
        conn.request("POST", url.path, body,
                     {"Authorization": "Bearer " + key, "Content-Type": "application/json"})
        response = conn.getresponse()
        if response.status != 200:
            hint = {400: "检查模型 ID 和接口格式", 401: "检查 API Key",
                    403: "检查模型权限", 404: "检查接口地址和模型 ID",
                    429: "检查额度或等待限流解除后重试"}.get(response.status, "检查服务状态")
            raise RuntimeError(f"模型接口 HTTP {response.status}，{hint}")
        if api == "chat":
            result = json.load(response)
            if not result.get("choices"):
                raise RuntimeError("没有收到 choices，请检查是否兼容 Chat Completions")
            choice = result["choices"][0]
            if choice.get("finish_reason") not in (None, "stop"):
                raise RuntimeError("生成未正常结束，未保存不完整的回复")
            raw = choice.get("message", {}).get("content")
            if not isinstance(raw, str) or not raw.strip():
                raise RuntimeError("没有收到可保存的 message.content 文本")
            return raw, result.get("model") or model
        result = None
        chunks = []
        if "application/json" in response.getheader("Content-Type", ""):
            result = json.load(response)
        else:
            for line in response:
                if not line.startswith(b"data:"):
                    continue
                payload = line[5:].strip()
                if payload == b"[DONE]":
                    break
                event = json.loads(payload)
                kind = event.get("type")
                if kind == "response.output_text.delta":
                    chunks.append(event["delta"])
                elif kind == "response.completed":
                    result = event["response"]
                    break
                elif kind in ("response.failed", "response.incomplete", "error"):
                    raise RuntimeError(f"模型未完成请求，事件 {kind}")
        if not result or result.get("status", "completed") != "completed":
            raise RuntimeError("未收到完整响应")
        raw = "".join(part["text"] for item in result.get("output", [])
                      if item["type"] == "message" for part in item["content"]
                      if part["type"] == "output_text") or "".join(chunks)
        if not raw.strip():
            raise RuntimeError("模型没有返回文本")
        return raw, result.get("model", model)
    finally:
        conn.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description="按题生成 SQL 原文，不连接数据库。")
    parser.add_argument("--source", choices=["env", "codex", "deepseek"], default="env",
                        help="deepseek 自动选择官方接口和 deepseek-flash，仅需密钥")
    parser.add_argument("--api", choices=["chat", "responses"],
                        help="DeepSeek 默认 chat，其他来源默认 responses")
    parser.add_argument("--template", type=Path, help="提示模板路径，默认 prompt_v1.md")
    parser.add_argument("--out", type=Path,
                        help="实验输出目录，换模型或模板时请换目录")
    parser.add_argument("--only", choices=[f"Q{i:02d}" for i in range(1, 16)])
    parser.add_argument("--dry-run", action="store_true", help="离线检查输入，不调用 API 或写文件")
    args = parser.parse_args(argv)
    deepseek = args.source == "deepseek"
    args.api = args.api or ("chat" if deepseek else "responses")
    if deepseek and args.api != "chat":
        parser.error("--source deepseek 自动使用 chat，请去掉 --api responses")
    if args.out is None:
        args.out = ROOT / "local-results" / ("deepseek-v1" if deepseek else "week14-v1")
    batch = list(prompts(args.template))
    if args.dry_run:
        items = [(qid, messages) for qid, messages in batch if not args.only or args.only == qid]
        for qid, messages in items:
            print(qid, messages[1]["content"].splitlines()[-1])
        print(f"共 {len(items)} 题，未发送请求。")
        return
    if args.source == "codex" and args.api != "responses":
        parser.error("--source codex 仅支持 responses。外部模型请使用 --source env")
    base, model, key = provider(args.source)
    if not base or not model:
        parser.error("请先设置 TEXT2SQL_BASE_URL 和 TEXT2SQL_MODEL")
    url = endpoint(base, args.api)
    endpoint_id = hashlib.sha256(url.geturl().encode()).hexdigest()
    folder = args.out / "raw"
    if folder.resolve() == (DOC / "round1/raw").resolve():
        parser.error("首轮原始结果已归档，请另选 --out 目录")
    print(f"{args.api} | {url.hostname} | {model} | {folder}")
    # Check the whole batch before sending the first billable request.
    pending = []
    for qid, messages in batch:
        target = folder / (qid + ".sql")
        meta = folder / (qid + ".json")
        digest = hashlib.sha256(json.dumps(messages, ensure_ascii=False).encode()).hexdigest()
        if not target.exists() and not meta.exists():
            if not args.only or args.only == qid:
                pending.append((qid, messages, target, meta, digest))
            continue
        if not target.is_file() or not meta.is_file():
            raise ValueError(f"{qid} 的原文和记录不成对，请检查输出目录")
        info = json.loads(meta.read_text(encoding="utf-8"))
        if (info["input_sha256"] != digest or info["model"] != model or
                info.get("api", "responses") != args.api or
                info.get("endpoint_sha256", endpoint_id) != endpoint_id or
                info["raw_sha256"] != hashlib.sha256(target.read_bytes()).hexdigest()):
            raise ValueError(f"{qid} 输入、接口、模型或原文有变化，请另选输出目录")
        if not args.only or args.only == qid:
            print(qid, "已保存，跳过")
    if not pending:
        return
    if not key:
        if not sys.stdin.isatty():
            variable = "DEEPSEEK_API_KEY" if deepseek else "TEXT2SQL_API_KEY"
            parser.error(f"非交互运行时请设置 {variable}")
        label = "DeepSeek API Key" if deepseek else "API Key"
        key = getpass.getpass(f"请输入 {label}（输入不显示）：").strip()
        if not key:
            parser.error("API Key 不能为空")
    folder.mkdir(exist_ok=True, parents=True)
    for qid, messages, target, meta, digest in pending:
        print(qid, "request", flush=True)
        raw, actual = request(url, args.api, model, key, messages)
        record = {"id": qid, "utc": dt.datetime.now(dt.timezone.utc).isoformat(),
                  "api": args.api, "endpoint_sha256": endpoint_id,
                  "model": model, "response_model": actual, "input_sha256": digest,
                  "raw_sha256": hashlib.sha256(raw.encode()).hexdigest()}
        with target.open("xb") as f:
            f.write(raw.encode())
        with meta.open("x", encoding="utf-8") as f:
            json.dump(record, f, ensure_ascii=False, indent=2)
        print(qid, len(raw), "characters saved", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, http.client.HTTPException, ValueError, RuntimeError, KeyError) as exc:
        raise SystemExit(f"生成中止，已保存的文件保留。{exc}") from None
