"""Pretend relay sites and services for the quota tests (127.0.0.1 only).

usage: server.py <file the two port numbers are written to>
The first path part picks the site, e.g. /newapi/api/usage/token/. The second
port stands for another host: it only counts the keys that reach it.
"""
import json
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = "Bearer sk-test"
leaked = []
status_keys = []

STATUS = {"quota_per_unit": 500000, "quota_display_type": "USD"}
SUBSCRIPTION = {"object": "billing_subscription", "hard_limit_usd": 20}
SITES = {
    "newapi": {
        "/api/usage/token/": {"code": True, "data": {"object": "token_usage", "total_granted": 5000000, "total_used": 1000000,
                                                       "total_available": 4000000, "unlimited_quota": False}},
        "/api/status": {"success": True, "data": STATUS},
        "/v1/dashboard/billing/subscription": SUBSCRIPTION,
        "/v1/dashboard/billing/usage": {"total_usage": 999},
    },
    "oneapi": {
        "/v1/dashboard/billing/subscription": SUBSCRIPTION,
        "/v1/dashboard/billing/usage": {"total_usage": 750},
        "/api/status": {"success": True, "data": {"quota_per_unit": 500000, "display_in_currency": True}},
    },
    "sub2api": {"/v1/usage": {"mode": "unrestricted", "isValid": True, "planName": "x", "remaining": 7.5, "balance": 7.5}},
    "openrouter": {"/api/v1/key": {"data": {"usage": 3, "limit": 10, "limit_remaining": 7}}},
    "mimoplan": {"/v1/platform/token_plan": {"object": "token_plan", "plan_code": "pro", "period": {"start_at": "2026-09-21 23:59:59", "end_at": "2027-09-21 23:59:59"},
                                              "quota": {"total_credits": 10000000, "used_credits": 1500000, "remaining_credits": 8500000}}},
    "mimo": {"/v1/platform/balance": {"object": "balance", "is_available": True, "balance_infos": [{"currency": "CNY", "frozen_balance": "0.50", "total_available": "500.50"}]}},
    "deepseek": {"/user/balance": {"is_available": True, "balance_infos": [{"currency": "CNY", "total_balance": "110.00"}]}},
    "xai": {"/v1/billing/teams/team-1/prepaid/balance": {"total": {"val": "-1000"}}},
    "venice": {"/api/v1/api_keys/rate_limits": {"data": {"balances": {"USD": 4.5, "DIEM": 0}}}},
    "zenmux": {"/api/v1/management/payg/balance": {"success": True, "data": {"currency": "usd", "total_credits": 12.5}}},
    "litellm": {"/key/info": {"info": {"spend": 3, "max_budget": 10}}},
    "custom": {"/me?unit=cent": {"wallet": [{"left": "1250"}]}},
    # Two pages, in dollars.
    "openai": {"/v1/organization/costs": {"data": [{"results": [{"amount": {"value": 1.5}}, {"amount": {"value": "2.5"}}]}], "has_more": True, "next_page": "p/2"},
               "/v1/organization/costs#p/2": {"data": [{"results": [{"amount": {"value": 6}}]}], "has_more": False, "next_page": None}},
    # Units missing: the raw numbers must not be shown.
    "nounits": {"/api/usage/token/": {"data": {"object": "token_usage", "total_available": 4000000}}, "/api/status": {"data": {}}},
}


# The same sites, where the second question is refused or fails: (path, status).
SITES |= {"zenmux403": SITES["zenmux"], "xaibusy": SITES["xai"], "litellmbusy": SITES["litellm"], "litellm403": SITES["litellm"]}
FAILS = {
    "zenmux403": ("/api/v1/management/subscription/detail", 403),
    "xaibusy": ("/v1/billing/teams/team-1/postpaid/invoice/preview", 503),
    "litellmbusy": ("/user/info", 503),
    "litellm403": ("/user/info", 403),
}

# Services that want the key in a header of their own: (header, answers).
OWN_HEADER = {
    "anthropic": ("x-api-key", {"/v1/organizations/cost_report": {"data": [{"results": [{"amount": "123.45"}, {"amount": "76.55"}]}], "has_more": False}}),
    "mistral": ("x-api-key", {"/v1/billing/budget": {"api_budget": {"usage_percentage": 20, "initial_budget": 100, "currency": "EUR"}}}),
    "eleven": ("xi-api-key", {"/v1/user/subscription": {"character_count": 2500, "character_limit": 10000, "tier": "starter"}}),
    "gemini": ("x-goog-api-key", {"/v1beta/models": {"models": [{"name": "models/x"}]}}),
    "customheader": ("api-key", {"/me": {"left": 5}}),
}


class Site(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def answer(self, code, body=b"", headers=()):
        self.send_response(code)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        site, _, rest = self.path[1:].partition("/")
        path = "/" + rest
        if site == "leaks":
            return self.answer(200, json.dumps({"leaked": len(leaked), "status": len(status_keys)}).encode())
        if site == "elsewhere":
            return self.answer(302, headers=[("Location", f"http://127.0.0.1:{other.server_port}{path}")])
        if site == "moved":  # redirect inside the same site
            return self.answer(307, headers=[("Location", "/sub2api" + path)])
        if site == "busy":
            return self.answer(429, headers=[("Retry-After", "90")])
        if site == "broken":
            return self.answer(502)
        if site == "html":  # a web page for every address, as many sites do
            return self.answer(200, b"<!doctype html><title>hi</title>")
        if path == "/api/status" and self.headers.get("Authorization"):
            status_keys.append(1)
        plain, _, query = path.partition("?")
        if site in OWN_HEADER:
            header, answers = OWN_HEADER[site]
            if self.headers.get(header) != "sk-test" or self.headers.get("Authorization"):
                return self.answer(400 if site == "gemini" else 401, b"{}")
            return self.answer(200, json.dumps(answers[plain]).encode()) if plain in answers else self.answer(404, b"{}")
        if site == "grokout":
            return self.answer(401, b"{}")
        if FAILS.get(site, ("", 0))[0] == path:
            return self.answer(FAILS[site][1], b"{}")
        if site == "grok":  # the login of the command-line tool, not a key
            if self.headers.get("Authorization") != "Bearer grok-token" or self.headers.get("x-xai-token-auth") != "xai-grok-cli":
                return self.answer(401, b"{}")
            return self.answer(200, json.dumps({"config": {"creditUsagePercent": 30, "currentPeriod": {"start": "2026-12-20T00:00:00Z", "end": "2026-12-27T00:00:00Z"}}}).encode())
        if site == "venice" and path == "/api/v1/billing/balance":  # admin keys only
            return self.answer(401, b"{}")
        answers = SITES.get(site, {})
        if path not in answers and plain in answers:
            page = urllib.parse.parse_qs(query).get("page")
            path = plain + ("#" + page[0] if page else "")
        if path not in answers:
            return self.answer(404, b"{}")
        if path != "/api/status" and self.headers.get("Authorization") != KEY:
            return self.answer(401, b"{}")
        self.answer(200, json.dumps(answers[path]).encode())

    def do_POST(self):  # Gemini CLI's two questions
        site, _, rest = self.path[1:].partition("/")
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        if site == "geminiout" or self.headers.get("Authorization") != "Bearer gemini-token":
            return self.answer(401, b"{}")
        if rest == "v1internal:loadCodeAssist" and body["metadata"]["pluginType"] == "GEMINI":
            return self.answer(200, json.dumps({"cloudaicompanionProject": "proj-1", "currentTier": {"name": "Standard"}}).encode())
        if site == "geminicli" and body == {"project": "proj-1"}:
            return self.answer(200, json.dumps({"buckets": [{"modelId": "gemini-3-pro", "remainingFraction": 0.25, "resetTime": "2026-12-24T00:00:00Z"}]}).encode())
        self.answer(403, b"{}")


class Other(Site):
    def do_GET(self):
        if any(self.headers.get(name) for name in ("Authorization", "x-api-key", "api-key", "x-goog-api-key", "xi-api-key")):
            leaked.append(1)
        self.answer(200, json.dumps(SITES["sub2api"]["/v1/usage"]).encode())


main = ThreadingHTTPServer(("127.0.0.1", 0), Site)
other = ThreadingHTTPServer(("127.0.0.1", 0), Other)
threading.Thread(target=other.serve_forever, daemon=True).start()
with open(sys.argv[1], "w") as file:
    file.write(str(main.server_port))
main.serve_forever()
