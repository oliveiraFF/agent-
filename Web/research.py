"""Search public pages within a selected Life Selector instance."""
import ipaddress
import re
from urllib.parse import parse_qs, urlencode, urlsplit

SEARCH_HOST = "html.duckduckgo.com"
RESULT_SELECTOR = ".result:not(.result--ad) a.result__a"
CHALLENGE_SELECTOR = "form#challenge-form, form[action*='anomaly'], #anomaly-modal"
LIMIT = 5
PENDING = {"queued", "waiting", "running"}
DNS_LABEL = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\Z")
NUMERIC_LABEL = re.compile(r"(?:[0-9]+|0x[0-9a-f]*)\Z")


def parse_url(value):
    if not value or "\\" in value or any(ch.isspace() or ord(ch) < 32 or ord(ch) == 127 for ch in value):
        return None
    parsed = urlsplit(value)
    if (parsed.scheme not in ("http", "https") or not parsed.hostname or
            parsed.username is not None or parsed.password is not None or "%" in parsed.netloc):
        return None
    if parsed.port is not None and parsed.port not in (80, 443):
        return None
    return parsed


def result_url(value):
    if not isinstance(value, str) or len(value) > 3500:
        return ""
    value = value.strip()
    if value.startswith("//"):
        value = "https:" + value
    try:
        parsed = parse_url(value)
        if parsed is None:
            return ""
        if parsed.hostname in ("duckduckgo.com", "html.duckduckgo.com") and parsed.path.rstrip("/") == "/l":
            value = parse_qs(parsed.query).get("uddg", [""])[0]
            parsed = parse_url(value)
            if parsed is None:
                return ""
        host = parsed.hostname.rstrip(".").lower()
        try:
            if not ipaddress.ip_address(host).is_global:
                return ""
        except ValueError:
            labels = host.split(".")
            if (len(host) > 253 or len(labels) < 2 or not all(DNS_LABEL.fullmatch(label) for label in labels) or
                    NUMERIC_LABEL.fullmatch(labels[-1]) or host.endswith((".local", ".localhost", ".internal"))):
                return ""
        return value if len(value) <= 2000 else ""
    except ValueError:
        return ""


def matches_query(url, query):
    try:
        parsed = parse_url(url)
        return (parsed is not None and parsed.scheme == "https" and parsed.hostname == SEARCH_HOST and
                parsed.path.rstrip("/") == "/html" and parse_qs(parsed.query).get("q") == [query])
    except (TypeError, ValueError):
        return False


def public_search(client, instance, raw):
    query = normalize_query(raw)
    expected = search_url(query)
    steps = [
        {"do": "browser.new_tab", "with": {"url": expected}, "timeout_ms": 12000},
        {"do": "browser.page_info", "output": "page"},
        {"do": "browser.exists", "with": {"selector": CHALLENGE_SELECTOR}, "output": "challenge"},
    ]
    for i in range(LIMIT):
        selector = "css=" + RESULT_SELECTOR + " >> nth=" + str(i)
        href = {"selector": selector, "name": "href"}
        steps.append({"do": "flow.if", "with": {
            "when": {"visible": selector},
            "then": [
                {"do": "browser.read_attr", "with": href, "output": f"before{i}", "timeout_ms": 800},
                {"do": "browser.read_text", "with": {"selector": selector, "max_length": 300},
                 "output": f"title{i}", "timeout_ms": 800},
                {"do": "browser.read_attr", "with": href, "output": f"link{i}", "timeout_ms": 800},
            ]
        }, "on_error": "continue"})
    steps.append({"do": "browser.page_info", "output": "final_page", "on_error": "continue"})
    run = get_run(client.call("automation_do", {
        "env_id": instance, "steps": steps, "wait": False, "timeout": 25, "after": "stop_if_started"
    }))
    return search_result(query, run)


def normalize_query(raw):
    if not isinstance(raw, str):
        raise ValueError("请输入查询关键词")
    query = " ".join(raw.split())
    if not query or len(query) > 240:
        raise ValueError("查询关键词需要 1–240 个字符")
    return query


def search_url(query):
    return "https://" + SEARCH_HOST + "/html/?" + urlencode({"q": query})


def get_run(response):
    run = response.get("run")
    if not isinstance(run, dict):
        raise ValueError("工作台未返回查询记录")
    return run


def query_run(client, instance, run_id):
    if not isinstance(run_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,160}", run_id):
        raise ValueError("工作台未返回查询编号")
    run = get_run(client.call("automation_run_detail", {"id": run_id}))
    if run.get("env") != instance or run.get("id") != run_id:
        raise ValueError("查询记录与资料号不一致")
    return run


def follow_search(client, instance, raw, run_id, resume=False):
    query = normalize_query(raw)
    run = query_run(client, instance, run_id)
    if resume and run.get("status") == "paused":
        client.call("automation_run_control", {"id": run_id, "action": "resume"})
        return search_result(query, dict(run, status="running"))
    return search_result(query, run)


def search_result(query, run):
    outputs = run.get("outputs") or {}
    if not isinstance(outputs, dict):
        outputs = {}
    before = outputs.get("page") or {}
    after = outputs.get("final_page") or {}
    initial_url = before.get("url", "") if isinstance(before, dict) else ""
    final_url = after.get("url", "") if isinstance(after, dict) else ""
    state = run.get("status")
    task = {"run": run.get("id", ""), "results": []}
    if state in PENDING:
        return dict(task, state="waiting", message="查询已提交，正在等待资料号返回结果。")
    if state == "paused":
        return dict(task, state="attention", resumable=True, message="处理浏览器中的提示后，可以继续这次查询。")
    if outputs.get("challenge") is True:
        return dict(task, state="attention", message="搜索页需要人工处理。可以在资料号里查看当前画面。")
    if state != "succeeded":
        return dict(task, state="failed", message="工作台未完成查询。可查看资料号中的页面状态。")
    if not matches_query(initial_url, query) or not matches_query(final_url, query):
        return dict(task, state="attention", message="页面已跳转或切换。请在资料号中核对。")
    found, seen = [], set()
    for i in range(LIMIT):
        href = outputs.get(f"link{i}")
        if href != outputs.get(f"before{i}"):
            continue
        title = outputs.get(f"title{i}")
        url = result_url(href)
        if isinstance(title, str) and title.strip() and url and url not in seen:
            found.append({"title": title.strip()[:300], "url": url})
            seen.add(url)
    if not found:
        return dict(task, state="empty", message="当前搜索页没有可确认的结果链接。")
    return dict(task, state="done", results=found)
