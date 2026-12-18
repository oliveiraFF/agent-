import sys
from pathlib import Path
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Web"))
from research import follow_search, public_search, result_url


class Workbench:
    def __init__(self, run):
        self.run = run
        self.calls = []

    def call(self, action, args):
        self.calls.append((action, args))
        return {"run": self.run}


class ResearchTest(unittest.TestCase):
    url = "https://html.duckduckgo.com/html/?q=Mac+%26+backup"

    def outputs(self, **extra):
        return dict(page={"url": self.url}, final_page={"url": self.url}, **extra)

    def test_public_results(self):
        run = Workbench({"status": "succeeded", "outputs": self.outputs(
            title0="第一条", title1="重复", title2="本机地址", title3="已移位",
            before0="//duckduckgo.com/l/?uddg=https%3A%2F%2Fsupport.apple.com%2F",
            link0="//duckduckgo.com/l/?uddg=https%3A%2F%2Fsupport.apple.com%2F",
            before1="https://support.apple.com/", link1="https://support.apple.com/",
            before2="https://127.0.0.1/private", link2="https://127.0.0.1/private",
            before3="https://example.com/", link3="https://example.org/",
        )})
        data = public_search(run, "test-env", " Mac &   backup ")
        self.assertEqual(data["results"], [{"title": "第一条", "url": "https://support.apple.com/"}])
        name, op = run.calls[0]
        self.assertEqual(name, "automation_do")
        self.assertEqual(op["env_id"], "test-env")
        self.assertIs(op["wait"], False)
        self.assertEqual(op["steps"][0]["with"], {"url": self.url})

    def test_follow_queued_and_paused_run(self):
        run = Workbench({"id": "run-1", "env": "test-env", "status": "waiting"})
        self.assertEqual(public_search(run, "test-env", "Mac & backup")["state"], "waiting")
        self.assertEqual(len(run.calls), 1)
        run.run["status"] = "paused"
        self.assertTrue(follow_search(run, "test-env", "Mac & backup", "run-1")["resumable"])
        result = follow_search(run, "test-env", "Mac & backup", "run-1", resume=True)
        self.assertEqual(result["state"], "waiting")
        self.assertEqual(run.calls[-1], ("automation_run_control", {"id": "run-1", "action": "resume"}))
        with self.assertRaises(ValueError):
            follow_search(run, "another-env", "Mac & backup", "run-1", resume=True)

    def test_challenge_requires_user(self):
        run = Workbench({"status": "succeeded", "outputs": self.outputs(challenge=True)})
        self.assertEqual(public_search(run, "test-env", "Mac & backup")["state"], "attention")

    def test_redirect_keeps_unrelated_results_out(self):
        run = Workbench({"status": "succeeded", "outputs": {
            "page": {"url": self.url},
            "final_page": {"url": "https://example.com/"},
            "titles": ["其他页面"],
            "link0": "https://example.com/"
        }})
        data = public_search(run, "test-env", "Mac & backup")
        self.assertEqual(data["state"], "attention")
        self.assertEqual(data["results"], [])

    def test_url_and_query_validation(self):
        for url in [
            "javascript:alert(1)", "https://localhost/", "http://192.168.5.1/", "https://u:p@example.com/",
            "https://@example.com/", "http://127.1/", "http://0x7f000001/", "http://%31%32%37.0.0.1/",
            "https://example.com:9000/", "https://example.com\\other.test/", "http://[::1]/",
            "//duckduckgo.com/l/?uddg=http%3A%2F%2F127.1%2F"
        ]:
            with self.subTest(url=url):
                self.assertEqual(result_url(url), "")
        run = Workbench({})
        with self.assertRaises(ValueError):
            public_search(run, "test-env", "   ")
        self.assertEqual(run.calls, [])


if __name__ == "__main__":
    unittest.main()
