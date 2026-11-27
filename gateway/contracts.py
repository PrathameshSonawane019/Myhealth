import base64
import binascii
import datetime
import json
import math
import re
import uuid


class GatewayError(Exception):
    def __init__(self, status, code):
        super().__init__(code)
        self.status = status
        self.code = code


def object_schema(**fields):
    return {"type": "object", "properties": fields,
            "required": list(fields), "additionalProperties": False}


def array(items):
    return {"type": "array", "items": items}


def optional(value):
    return {"anyOf": [value, {"type": "null"}]}


def choices(*values):
    return {"type": "string", "enum": list(values)}


TEXT = {"type": "string"}
INT = {"type": "integer"}
NUMBER = {"type": "number"}
VERSION = {"type": "integer", "enum": [1]}
SLOTS = ("breakfast", "lunch", "dinner")
ACTIONS = ("shorten_workout", "propose_reschedule", "suggest_meal", "swap_meal")
MEAL_ACTIONS = ("suggest_meal", "swap_meal")
NUTRIENTS = {
    "energy": ("kcal", "kJ"), "protein": ("g", "mg"), "fibre": ("g", "mg"),
    "salt": ("g", "mg"), "carbohydrate": ("g", "mg"), "sugars": ("g", "mg"),
    "fat": ("g", "mg"), "saturates": ("g", "mg"), "sodium": ("mg", "g"),
}
PRECISION = choices("clear", "uncertain", "unknown")
SOURCE = choices("label", "manual", "estimate", "database")
COACH = object_schema(
    schema_version=VERSION, display_text=TEXT, evidence_ids=array(TEXT),
    question=optional(object_schema(text=TEXT, choices=array(TEXT))),
    proposal=optional(object_schema(
        type=choices(*ACTIONS), target_id=TEXT, reason=TEXT, plan_revision=INT,
        parameters=object_schema(
            duration_minutes=optional(INT), start_minute=optional(INT), meal_slot=optional(choices(*SLOTS)),
        ),
    )),
)
FOOD = object_schema(
    schema_version=VERSION, name=optional(TEXT),
    basis=choices("per_100_g", "per_100_ml", "per_serving", "per_package", "per_piece", "unknown"),
    source=SOURCE, precision=PRECISION, raw_label=optional(TEXT), clarification=optional(TEXT),
    declared_size=optional(object_schema(
        amount=NUMBER, unit=choices("g", "ml"), for_unit=choices("serving", "package", "piece"),
    )),
    nutrients=array(object_schema(
        key=choices(*NUTRIENTS), amount=optional(NUMBER), unit=choices("kcal", "kJ", "g", "mg"),
        source=SOURCE, precision=PRECISION, raw=optional(TEXT),
    )),
)
EVIDENCE = array(object_schema(id=TEXT, summary=TEXT))
SCOPE = object_schema(
    day=TEXT, now_minute=INT, diet=optional(TEXT), meal_revision=INT, allowed_actions=array(choices(*ACTIONS)),
    movement=optional(object_schema(
        id=TEXT, revision=INT, title=TEXT, minutes=optional(INT), start_minute=optional(INT),
    )),
    meals=array(object_schema(
        id=TEXT, slot=choices(*SLOTS), name=TEXT, prep_minutes=optional(INT), is_swap={"type": "boolean"},
    )),
    evidence=EVIDENCE,
    history=array(object_schema(role=choices("user", "assistant"), text=TEXT)),
)
COACH_REQUEST = object_schema(
    schema_version=VERSION, request_id=TEXT, intent=choices("chat", "meals"),
    locale=choices("en-GB", "de-DE"), text=TEXT, scope=SCOPE,
)
FOOD_REQUEST = object_schema(
    schema_version=VERSION, request_id=TEXT, mode=choices("label", "barcode", "meal_photo", "text"),
    locale=choices("en-GB", "de-DE"), text=optional(TEXT), image=optional(TEXT),
)
REVIEW_REQUEST = object_schema(schema_version=VERSION, request_id=TEXT, locale=choices("en-GB", "de-DE"),
                               start=TEXT, end=TEXT, evidence=EVIDENCE)
REQUESTS = {"/v1/coach/turn": COACH_REQUEST, "/v1/food/parse": FOOD_REQUEST, "/v1/reviews/draft": REVIEW_REQUEST}
MAX_IMAGE_BYTES = 650_000


def parse_json(raw):
    def unique(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ValueError("duplicate member")
        return result

    def invalid_number(_):
        raise ValueError("non-finite number")

    return json.loads(raw, object_pairs_hook=unique, parse_constant=invalid_number)


def matches(value, schema):
    if "anyOf" in schema:
        return any(matches(value, item) for item in schema["anyOf"])
    kind = schema["type"]
    if kind == "object":
        fields = schema["properties"]
        return type(value) is dict and value.keys() == fields.keys() and all(
            matches(value[key], item) for key, item in fields.items()
        )
    if kind == "array":
        return type(value) is list and all(matches(item, schema["items"]) for item in value)
    valid = {
        "null": value is None,
        "string": type(value) is str,
        "boolean": type(value) is bool,
        "integer": type(value) is int,
        "number": type(value) in (int, float) and abs(value) <= 1e12 and math.isfinite(value),
    }[kind]
    return valid and ("enum" not in schema or value in schema["enum"])


def bounded(value, maximum, minimum=1):
    return (isinstance(value, str) and minimum <= len(value.strip()) and len(value) <= maximum
            and re.search(r"[\x00\ud800-\udfff]", value) is None)


def identifier(value):
    return isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9:_/-]{1,100}", value) is not None


def civil_day(value):
    parsed = datetime.date.fromisoformat(value)
    if parsed.isoformat() != value:
        raise ValueError("invalid civil day")
    return parsed


def valid_evidence(items):
    return (len(items) <= 22 and len({item["id"] for item in items}) == len(items)
            and all(identifier(item["id"]) and bounded(item["summary"], 480) for item in items))


def _valid_coach_scope(scope):
    civil_day(scope["day"])
    actions = scope["allowed_actions"]
    movement = scope["movement"]
    meals = scope["meals"]
    return (
        0 <= scope["now_minute"] < 1440 and 0 <= scope["meal_revision"] <= 1_000_000
        and (scope["diet"] is None or bounded(scope["diet"], 180))
        and len(actions) == len(set(actions))
        and (movement is not None or all(action in MEAL_ACTIONS for action in actions))
        and (movement is None or (
            identifier(movement["id"]) and bounded(movement["title"], 120)
            and 1 <= movement["revision"] <= 1_000_000
            and (movement["minutes"] is None or 1 <= movement["minutes"] <= 1440)
            and (movement["start_minute"] is None or 0 <= movement["start_minute"] < 1440)
        ))
        and len(meals) <= 12 and len({item["id"] for item in meals}) == len(meals)
        and all(identifier(item["id"]) and bounded(item["name"], 120)
                and (item["prep_minutes"] is None or 1 <= item["prep_minutes"] <= 1440)
                for item in meals)
        and all(any(item["is_swap"] == (action == "swap_meal") for item in meals)
                for action in actions if action in MEAL_ACTIONS)
        and valid_evidence(scope["evidence"])
        and len(scope["history"]) <= 4 and all(bounded(item["text"], 1200) for item in scope["history"])
    )


def _valid_photo(value):
    if not bounded(value, 870_000):
        return False
    try:
        decoded = base64.b64decode(value, validate=True)
    except (ValueError, binascii.Error):
        return False
    return 8 <= len(decoded) <= MAX_IMAGE_BYTES and decoded.startswith(b"\xff\xd8\xff") and decoded.endswith(b"\xff\xd9")


def validate_request(path, value):
    try:
        if not matches(value, REQUESTS[path]) or str(uuid.UUID(value["request_id"])) != value["request_id"]:
            raise ValueError("invalid request")
        if path == "/v1/coach/turn":
            valid = (bounded(value["text"], 1200) and _valid_coach_scope(value["scope"])
                     and (value["intent"] != "meals" or value["scope"]["movement"] is None))
        elif path == "/v1/food/parse":
            image, text = value["image"], value["text"]
            valid = (image is None and value["mode"] == "text" and bounded(text, 1200)) or (
                text is None and value["mode"] != "text" and _valid_photo(image)
            )
        else:
            start, end = civil_day(value["start"]), civil_day(value["end"])
            valid = start.weekday() == 0 and 0 <= (end - start).days <= 6 and valid_evidence(value["evidence"])
        if not valid:
            raise ValueError("invalid request")
    except (ValueError, TypeError, RecursionError, OverflowError):
        raise GatewayError(400, "invalid_request") from None
    return value


def _valid_proposal(proposal, scope):
    action = proposal["type"]
    if action not in scope["allowed_actions"] or not bounded(proposal["reason"], 200):
        return False
    target = proposal["target_id"]
    params = proposal["parameters"]
    duration, start, slot = params["duration_minutes"], params["start_minute"], params["meal_slot"]
    if action in MEAL_ACTIONS:
        return (duration is None and start is None and proposal["plan_revision"] == scope["meal_revision"]
                and any(item["id"] == target and item["slot"] == slot
                        and item["is_swap"] == (action == "swap_meal") for item in scope["meals"]))
    movement = scope["movement"]
    if movement is None or target != movement["id"] or proposal["plan_revision"] != movement["revision"] or slot is not None:
        return False
    if action == "shorten_workout":
        return start is None and duration is not None and 1 <= duration < (movement["minutes"] or 1440)
    return (duration is None and start is not None and scope["now_minute"] < start < 1440
            and start != movement["start_minute"] and start + (movement["minutes"] or 1) <= 1440)


def _valid_food(value, mode):
    fields = value["nutrients"]
    size = value["declared_size"]
    basis = value["basis"]
    source = value["source"]
    size_matches = (
        size is None or (0 < size["amount"] <= 100_000 and basis != "unknown"
                        and (basis in ("per_100_g", "per_100_ml") or basis == "per_" + size["for_unit"])
                        and (basis != "per_100_g" or size["unit"] == "g")
                        and (basis != "per_100_ml" or size["unit"] == "ml"))
    )
    return (
        source != "database" and (mode != "meal_photo" or source == "estimate")
        and (value["name"] is None or bounded(value["name"], 120))
        and (value["raw_label"] is None or bounded(value["raw_label"], 1500))
        and (value["clarification"] is None or bounded(value["clarification"], 240))
        and size_matches and len(fields) <= len(NUTRIENTS)
        and len({item["key"] for item in fields}) == len(fields)
        and all(item["unit"] in NUTRIENTS[item["key"]] and item["source"] == source
                and (item["raw"] is None or bounded(item["raw"], 160))
                and (item["amount"] is None or (
                    0 <= item["amount"] <= 1_000_000 and item["precision"] != "unknown" and basis != "unknown"
                )) for item in fields)
    )


def validate_result(path, value, request):
    try:
        if path == "/v1/food/parse":
            valid = matches(value, FOOD) and _valid_food(value, request["mode"])
        else:
            valid = matches(value, COACH)
            if valid:
                scope = request.get("scope")
                evidence = (scope or request)["evidence"]
                allowed = {item["id"] for item in evidence}
                references = value["evidence_ids"]
                question = value["question"]
                proposal = value["proposal"]
                valid = (
                    bounded(value["display_text"], 1200)
                    and len(references) <= 8 and len(set(references)) == len(references)
                    and all(item in allowed for item in references)
                    and (question is None or (bounded(question["text"], 240)
                         and len(question["choices"]) <= 3 and all(bounded(item, 65) for item in question["choices"])))
                    and (proposal is None or (scope is not None and proposal["target_id"] in references
                                              and _valid_proposal(proposal, scope)))
                )
        if not valid:
            raise ValueError("invalid model result")
    except (ValueError, TypeError, RecursionError, OverflowError):
        raise GatewayError(502, "invalid_output") from None
    return value
