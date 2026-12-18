"""Expose only the desktop app's fixed Life Selector operations."""
import importlib.util
import json
import re
import sys
from research import follow_search, public_search, result_url

def fields(row, names):
    return {key: row[key] for key in names.split() if key in row}

def handle(client, payload):
    action = payload["op"]
    if action == "portal":
        return {"url": client.url}
    data = client.call("workbench_overview", {})
    instances = [row for row in data.get("environments", []) if row.get("mode") in ("browser", "hybrid")]
    countries = [fields(row, "code name") for row in data.get("countries", [])]
    if action == "overview":
        return {"instances": [fields(row, "id name mode status browser_state country country_name last_active_at exit_name") for row in instances],
                "countries": countries}
    def lines(country):
        if country not in {row.get("code") for row in countries}:
            raise ValueError("此地区当前不可用")
        value = client.call("lines_list", {"code": country})
        entries = value.get("lines", []) if isinstance(value, dict) else value
        return [fields(row, "id name node label kind healthy latency_ms latency available probed_at")
                for row in entries if isinstance(row, dict)]
    if action == "lines":
        return {"lines": lines(payload.get("country"))}
    instance = next((row for row in instances if row.get("id") == payload.get("id")), None)
    if instance is None:
        raise ValueError("未找到浏览器实例")
    args = {"id": instance["id"]}
    if action == "research":
        if instance.get("browser_state") != "running":
            raise ValueError("请先开启这一个资料号的浏览器")
        return {"research": public_search(client, instance["id"], payload.get("query"))}
    if action in ("researchCheck", "researchResume"):
        return {"research": follow_search(client, instance["id"], payload.get("query"),
                                          payload.get("run"), resume=action == "researchResume")}
    if action == "researchOpen":
        if instance.get("browser_state") != "running":
            raise ValueError("请先开启查询时使用的资料号")
        url = result_url(payload.get("url"))
        if not url:
            raise ValueError("无法打开该来源链接")
        response = client.call("automation_do", {"env_id": instance["id"],
                   "steps": [{"do": "browser.new_tab", "with": {"url": url}, "timeout_ms": 12000}],
                   "wait": True, "after": "stop_if_started", "timeout": 20})
        if not isinstance(response.get("run"), dict) or response["run"].get("status") != "succeeded":
            raise ValueError("资料号未能打开来源页面")
        return {"opened": True}
    result = None
    if action == "rename":
        name = payload.get("name", "").strip()
        if not name or len(name) > 50:
            raise ValueError("名称需要 1–50 个字符")
        result = client.call("instance_edit", dict(args, name=name))
    elif action in ("start", "stop"):
        if action == "start" and instance.get("mode") == "hybrid" and instance.get("status") == "running":
            result = client.call("instance_part", dict(args, part="browser", state="running"))
        else:
            result = client.call("instance_" + action, args)
    elif action == "switch":
        country, line = payload.get("country"), payload.get("line")
        if not line or not any(row.get("id", row.get("node")) == line for row in lines(country)):
            raise ValueError("线路已变更，请重新读取")
        result = client.call("instance_edit", dict(args, country=country, line=line))
    elif action in ("ip", "preview"):
        if instance.get("browser_state") != "running":
            raise ValueError("请先开启该实例的浏览器")
        if action == "ip":
            data = client.call("instance_check_ip", args)
            info = data.get("result") or data
            allowed = "ip country region city isp native risk risk_score latency_ms elapsed_ms network_type checked_at country_name proxy ip_type"
            return {"info": fields(info, allowed)}
        result = client.call("automation_do", {"env_id": args["id"], "steps": [{"do": "browser.screenshot"}],
                                              "wait": True, "timeout": 20, "after": "stop_if_started"})
        run = result.get("run") or result.get("run_id") or result.get("id")
        if isinstance(run, dict):
            run = run.get("id") or run.get("run_id")
        if not isinstance(run, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,160}", run):
            raise ValueError("工作台未返回截图记录")
        shot = client.call("automation_run_shot", {"id": run, "name": "1.png"})
        if shot.get("mime") not in ("image/png", "image/jpeg") or shot.get("bytes", 0) > 3_000_000:
            raise ValueError("截图格式或大小不支持")
        return {"image": shot["__image__"], "mime": shot["mime"]}
    else:
        raise ValueError("未知工作台操作")
    if isinstance(result, dict) and (result.get("ok") is False or result.get("success") is False or result.get("error")):
        raise ValueError("工作台拒绝了操作。请确认实例状态后重试。")
    return {"submitted": True}

def main():
    spec = importlib.util.spec_from_file_location("console_life", sys.argv[1])
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    try:
        result = dict(handle(mod.Client(), json.load(sys.stdin)), ok=True)
    except ValueError as error:
        result = {"ok": False, "error": str(error)}
    except (mod.ClientError, OSError, KeyError, TypeError) as error:
        if "登录" in str(error) or "401" in str(error):
            result = {"ok": False, "state": "login", "error": "请重新登录人生选择器"}
        else:
            result = {"ok": False, "error": "工作台未完成操作，请在工作台核对实例状态。"}
    print(json.dumps(result, ensure_ascii=False))

if __name__ == "__main__":
    main()
