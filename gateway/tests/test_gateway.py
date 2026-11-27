import base64
import copy
import http.client
import io
import json
import sqlite3
import tempfile
import threading
import unittest
import urllib.error
import uuid
from contextlib import closing
from pathlib import Path

from gateway.contracts import GatewayError, validate_request, validate_result
from gateway.provider import MODEL, OpenAIProvider, RESPONSES_URL
from gateway.server import GatewayServer
from gateway.state import GatewayState


COACH = "/v1/coach/turn"
FOOD = "/v1/food/parse"
REVIEW = "/v1/reviews/draft"


def coach_request():
    return {
        "schema_version": 1, "request_id": str(uuid.uuid4()), "text": "I have 20 minutes.",
        "locale": "en-GB", "intent": "chat",
        "scope": {
            "day": "2026-11-27", "now_minute": 420, "diet": None, "meal_revision": 0,
            "allowed_actions": ["shorten_workout"], "meals": [], "history": [],
            "movement": {"id": "session", "revision": 3, "title": "Session", "minutes": 35, "start_minute": 480},
            "evidence": [{"id": "session", "summary": "Session planned for 35 minutes."}],
        },
    }


def coach_result():
    return {
        "schema_version": 1, "display_text": "Review a shorter session.", "evidence_ids": ["session"],
        "question": None, "proposal": {"type": "shorten_workout", "target_id": "session", "plan_revision": 3,
                                      "reason": "Available time changed.", "parameters": {
                                          "duration_minutes": 20, "start_minute": None, "meal_slot": None,
                                      }},
    }


def food_request():
    return {"schema_version": 1, "request_id": str(uuid.uuid4()), "locale": "de-DE", "mode": "text",
            "text": "Pro 100 g: 133 kcal, Eiweiß unlesbar.", "image": None}


def food_result():
    return {"schema_version": 1, "name": None, "basis": "per_100_g", "source": "manual", "precision": "uncertain",
            "raw_label": "133 kcal, Eiweiß unlesbar", "clarification": None, "declared_size": None, "nutrients": [
                {"key": "energy", "amount": 133, "unit": "kcal", "source": "manual", "precision": "clear", "raw": "133 kcal"},
                {"key": "protein", "amount": None, "unit": "g", "source": "manual", "precision": "unknown", "raw": None},
            ]}


def review_request():
    return {"schema_version": 1, "request_id": str(uuid.uuid4()), "locale": "en-GB",
            "start": "2026-11-23", "end": "2026-11-27", "evidence": [{"id": "coverage", "summary": "Food logged on two days."}]}


def review_result():
    return {"schema_version": 1, "display_text": "Try logging one meal on more days.",
            "evidence_ids": ["coverage"], "question": None, "proposal": None}


class Contracts(unittest.TestCase):
    def test_proposal_requires_matching_action_target_revision_and_evidence(self):
        request = coach_request()
        self.assertEqual(validate_request(COACH, request), request)
        self.assertEqual(validate_result(COACH, coach_result(), request), coach_result())
        for key, value in {"plan_revision": 2, "target_id": "different", "type": "set_calorie_target"}.items():
            with self.subTest(key=key):
                result = coach_result()
                result["proposal"][key] = value
                with self.assertRaisesRegex(GatewayError, "invalid_output"):
                    validate_result(COACH, result, request)
        for key, value in {"evidence_ids": ["invented"], "question": {"text": "Pick", "choices": ["1", "2", "3", "4"]}}.items():
            with self.subTest(key=key), self.assertRaisesRegex(GatewayError, "invalid_output"):
                validate_result(COACH, {**coach_result(), key: value}, request)
        request["intent"] = "meals"
        with self.assertRaisesRegex(GatewayError, "invalid_request"):
            validate_request(COACH, request)

    def test_food_amounts_need_a_matching_basis_and_set_of_units(self):
        request, result = food_request(), food_result()
        self.assertIsNone(validate_result(FOOD, result, request)["nutrients"][1]["amount"])
        for key, value in {"unit": "g", "amount": True, "source": "estimate", "precision": "unknown"}.items():
            wrong = copy.deepcopy(result)
            wrong["nutrients"][0][key] = value
            with self.subTest(key=key), self.assertRaisesRegex(GatewayError, "invalid_output"):
                validate_result(FOOD, wrong, request)
        for wrong in ({**result, "basis": "unknown"}, {**result, "source": "database"}):
            with self.assertRaisesRegex(GatewayError, "invalid_output"):
                validate_result(FOOD, wrong, request)
        jpg = base64.b64encode(b"\xff\xd8\xfftest\xff\xd9").decode()
        photo = {**request, "mode": "meal_photo", "text": None, "image": jpg}
        self.assertEqual(validate_request(FOOD, photo), photo)
        with self.assertRaisesRegex(GatewayError, "invalid_request"):
            validate_request(FOOD, {**photo, "text": "Also sending text"})
        with self.assertRaisesRegex(GatewayError, "invalid_output"):
            validate_result(FOOD, result, photo)

    def test_weekly_is_read_only_with_valid_window(self):
        request = review_request()
        self.assertEqual(validate_request(REVIEW, request), request)
        self.assertEqual(validate_result(REVIEW, review_result(), request), review_result())
        with self.assertRaisesRegex(GatewayError, "invalid_request"):
            validate_request(REVIEW, {**request, "start": "2026-11-24"})
        with self.assertRaisesRegex(GatewayError, "invalid_output"):
            validate_result(REVIEW, {**review_result(), "proposal": coach_result()["proposal"]}, request)


class FakeOpener:
    def __init__(self, response=None, error=None):
        self.response = response
        self.error = error
        self.payload = self.url = self.timeout = None

    def open(self, request, timeout):
        self.payload = json.loads(request.data)
        self.url = request.full_url
        self.timeout = timeout
        if self.error:
            raise self.error
        return io.BytesIO(json.dumps(self.response).encode())


class Provider(unittest.TestCase):
    def test_private_standalone_structured_request_sends_one_image(self):
        extraction = {**food_result(), "source": "label"}
        extraction["nutrients"] = [{**item, "source": "label"} for item in extraction["nutrients"]]
        envelope = {"status": "completed", "output": [
            {"type": "reasoning"}, {"type": "message", "content": [{"type": "output_text", "text": json.dumps(extraction)}]},
        ]}
        opener = FakeOpener(envelope)
        provider = OpenAIProvider("local-test-key", timeout=6, opener=opener)
        request = {**food_request(), "image": "cropbytes", "mode": "label", "text": None}
        self.assertEqual(provider.run(FOOD, request), extraction)
        self.assertEqual(opener.url, RESPONSES_URL)
        self.assertEqual(opener.timeout, 6)
        body = opener.payload
        self.assertEqual(body["model"], "gpt-6.2-astra")
        self.assertEqual(body["model"], MODEL)
        self.assertIs(body["store"], False)
        self.assertIs(body["text"]["format"]["strict"], True)
        self.assertNotIn("tools", body)
        self.assertNotIn("previous_response_id", body)
        messages = body["input"][0]["content"]
        self.assertEqual(messages[1]["image_url"], "data:image/jpeg;base64,cropbytes")
        self.assertNotIn("image", json.loads(messages[0]["text"]))
        self.assertEqual(len(messages), 2)

    def test_provider_timeout_refusal_and_invalid_output_are_normalized(self):
        refused = {"status": "completed", "output": [{"type": "message", "content": [{"type": "refusal"}]}]}
        bad = {"status": "completed", "output": [{"type": "message", "content": [{"type": "output_text", "text": "{}"}]}]}
        cases = [
            (FakeOpener(error=TimeoutError()), "provider_timeout"),
            (FakeOpener(error=urllib.error.HTTPError(RESPONSES_URL, 429, "test", {}, None)), "provider_limit"),
            (FakeOpener({"status": "incomplete"}), "provider_incomplete"),
            (FakeOpener(refused), "provider_refusal"),
            (FakeOpener(bad), "invalid_output"),
        ]
        for opener, expected in cases:
            with self.subTest(expected=expected), self.assertRaisesRegex(GatewayError, expected):
                OpenAIProvider("local-test-key", opener=opener).run(COACH, coach_request())


class LocalProvider:
    def __init__(self):
        self.calls = []
        self.invalid = False

    def run(self, path, request):
        self.calls.append(path)
        if self.invalid:
            return {"fake": "invalid response"}
        return {COACH: coach_result, FOOD: food_result, REVIEW: review_result}[path]()


class HttpGateway(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="transformation-gateway-test-")
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "test.sqlite3"
        self.seconds = 1_796_000_000
        self.state = GatewayState(self.path, install_daily=6, install_minute=2, now=lambda: self.seconds)
        self.provider = LocalProvider()
        self.server = GatewayServer(("127.0.0.1", 0), self.state, self.provider, telemetry=False)
        thread = threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True)
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def post(self, path, payload, token=None):
        client = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=3)
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        try:
            client.request("POST", path, json.dumps(payload), headers)
            response = client.getresponse()
            self.assertEqual(response.headers["Cache-Control"], "no-store")
            return response.status, json.loads(response.read())
        finally:
            client.close()

    def test_routes_one_time_credentials_request_limit_and_no_diary_content_in_state(self):
        request = coach_request()
        self.assertEqual(self.post(COACH, request)[0], 401)
        code = self.state.create_code()
        status, install = self.post("/v1/enroll", {"code": code})
        self.assertEqual(status, 200)
        token = install["token"]
        self.assertEqual(self.post("/v1/enroll", {"code": code})[0], 401)
        self.assertEqual(self.post("/v1/session", {}, token)[1]["installation_id"], install["installation_id"])
        self.assertEqual(self.post(COACH, request, token), (200, coach_result()))
        self.assertEqual(self.post(COACH, request, token)[0], 409)
        self.assertEqual(self.post(FOOD, food_request(), token), (200, food_result()))
        self.assertEqual(self.post(REVIEW, review_request(), token), (429, {"error": {"code": "gateway_budget"}}))
        self.seconds += 61
        self.assertEqual(self.post(REVIEW, review_request(), token), (200, review_result()))
        self.assertTrue(self.state.revoke(install["installation_id"]))
        self.assertEqual(self.post(COACH, coach_request(), token)[0], 401)
        self.assertEqual(self.provider.calls, [COACH, FOOD, REVIEW])
        with closing(sqlite3.connect(self.path)) as db:
            rows = "\n".join(db.iterdump())
        for private_value in (code, token, request["text"], food_request()["text"]):
            self.assertNotIn(private_value, rows)

    def test_expired_code_and_invalid_reply_produce_typed_errors(self):
        expired = self.state.create_code()
        self.seconds += 1201
        self.assertEqual(self.post("/v1/enroll", {"code": expired})[0], 401)
        _, install = self.post("/v1/enroll", {"code": self.state.create_code()})
        self.provider.invalid = True
        self.assertEqual(self.post(COACH, coach_request(), install["token"]), (502, {"error": {"code": "invalid_output"}}))


if __name__ == "__main__":
    unittest.main()
