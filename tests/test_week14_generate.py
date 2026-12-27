"""Offline protocol tests. Never send a key, access SQL Server, or call a model."""
from io import BytesIO
import json

import pytest

from database.phase4.week14 import generate


@pytest.fixture
def fake_api(monkeypatch):
    calls = []
    monkeypatch.setenv("TEXT2SQL_BASE_URL", "https://example.invalid/v1/")
    monkeypatch.setenv("TEXT2SQL_MODEL", "demo-model")
    monkeypatch.setenv("TEXT2SQL_API_KEY", "fake-key")

    class Connection:
        def __init__(self, host, port, timeout):
            assert host == "example.invalid"

        def request(self, method, path, body, headers):
            assert method == "POST" and headers["Authorization"] == "Bearer fake-key"
            calls.append((path, json.loads(body)))

        def getresponse(self):
            path, data = calls[-1]
            if path == "/v1/chat/completions":
                assert data["stream"] is False
                choice = {"finish_reason": "stop", "message": {
                    "content": "-- 原样\r\nSELECT 1;\n", "reasoning_content": "discard"}}
                response = BytesIO(json.dumps({"choices": [choice]}).encode())
            else:
                assert path == "/v1/responses" and data["stream"] is True
                response = BytesIO(
                    b'data: {"type":"response.output_text.delta","delta":"SELECT 2;"}\n'
                    b'data: {"type":"response.completed","response":{"status":"completed"}}\n')
                response.getheader = lambda *_: "text/event-stream"
            response.status = 200
            return response

        def close(self):
            pass

    monkeypatch.setattr(generate.http.client, "HTTPSConnection", Connection)
    return calls


def test_chat_resume_and_isolation(fake_api, tmp_path, monkeypatch):
    args = ["--api", "chat", "--out", str(tmp_path)]
    generate.main(args + ["--only", "Q01"])
    assert len(fake_api) == 1
    generate.main(args)
    generate.main(args)
    assert len(fake_api) == 15
    for (_, data), (_, messages) in zip(fake_api, generate.prompts(), strict=True):
        assert data["messages"] == messages
        assert "可手算的业务样例" not in messages[1]["content"]
    raw = tmp_path / "raw"
    assert (raw / "Q01.sql").read_bytes() == "-- 原样\r\nSELECT 1;\n".encode()
    assert all(b"fake-key" not in f.read_bytes() for f in raw.iterdir())
    monkeypatch.setenv("TEXT2SQL_MODEL", "different")
    with pytest.raises(ValueError, match="另选输出目录"):
        generate.main(args)
    assert len(fake_api) == 15


def test_responses_and_preview(fake_api, tmp_path):
    args = ["--out", str(tmp_path), "--only", "Q07"]
    generate.main(args + ["--dry-run"])
    assert not fake_api and not list(tmp_path.iterdir())
    generate.main(args)
    assert "M001" in fake_api[0][1]["input"][1]["content"]
    assert (tmp_path / "raw/Q07.sql").read_bytes() == b"SELECT 2;"


def test_endpoint():
    full = "https://example.invalid/v1/chat/completions"
    assert generate.endpoint(full, "chat").geturl() == full
    for bad in ["http://example.invalid", "https://example.invalid/v1?key=x",
                "https://example.invalid/v1/responses"]:
        with pytest.raises(ValueError):
            generate.endpoint(bad, "chat")


def test_deepseek_preset(monkeypatch, tmp_path):
    monkeypatch.setattr(generate, "ROOT", tmp_path)
    monkeypatch.setenv("TEXT2SQL_BASE_URL", "sk-misplaced")
    monkeypatch.setenv("TEXT2SQL_API_KEY", "old-key")
    monkeypatch.delenv("DEEPSEEK_API_KEY", raising=False)
    monkeypatch.setattr(generate.sys.stdin, "isatty", lambda: True)
    monkeypatch.setattr(generate.getpass, "getpass", lambda _: "sk-test")

    def mock_request(url, api, model, key, messages):
        assert url.geturl() == "https://api.deepseek.com/chat/completions"
        assert (api, model, key) == ("chat", "deepseek-flash", "sk-test")
        return "SELECT 1;", model

    monkeypatch.setattr(generate, "request", mock_request)
    generate.main(["--source", "deepseek", "--only", "Q01"])
    raw = tmp_path / "local-results/deepseek-v1/raw"
    assert (raw / "Q01.sql").read_text() == "SELECT 1;"
    assert "sk-test" not in (raw / "Q01.json").read_text(encoding="utf-8")
    with pytest.raises(ValueError, match="--source deepseek") as error:
        generate.endpoint("sk-misplaced", "chat")
    assert "sk-misplaced" not in str(error.value)
