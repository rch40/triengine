"""Worker Lambda: consumes Strava events from SQS.

For each activity create/update it fetches the activity and its streams,
stores the raw JSON in S3 and a summary row in DynamoDB. Brick detection and
the decoupling calculation are Phase 2 and will hang off process_event().

Partial batch responses: we return the IDs of failed messages only, so one
bad message doesn't make SQS redeliver the whole batch. After maxReceiveCount
failures a message moves to the dead-letter queue.
"""

import json
import logging

from triengine.config import get_settings
from triengine.models import StravaEvent
from triengine.storage import Storage
from triengine.strava import NotFound, StravaClient

logger = logging.getLogger()
logger.setLevel(logging.INFO)

_storage: Storage | None = None
_strava: StravaClient | None = None


def _deps() -> tuple[Storage, StravaClient]:
    # Built once per execution environment and reused on warm starts.
    global _storage, _strava
    s = get_settings()
    if _storage is None:
        _storage = Storage(s.raw_bucket, s.table_name)
    if _strava is None:
        _strava = StravaClient(s.oauth_secret_id)
    return _storage, _strava


def process_event(event: StravaEvent, storage: Storage, strava: StravaClient) -> str:
    if event.object_type == "athlete":
        if str(event.updates.get("authorized", "")).lower() == "false":
            logger.warning("Athlete %s deauthorized the app", event.owner_id)
            return "deauthorized"
        return "ignored"

    if event.aspect_type == "delete":
        storage.delete_activity(event.owner_id, event.object_id)
        return "deleted"

    try:
        activity = strava.get_activity(event.object_id)
        streams = strava.get_streams(event.object_id)
    except NotFound:
        logger.info("Activity %s not found or not visible; skipping", event.object_id)
        return "not_found"

    key = storage.put_raw(event.owner_id, event.object_id, activity, streams)
    storage.put_summary(event.owner_id, activity, key)
    return "stored"


def handler(event: dict, context) -> dict:
    storage, strava = _deps()
    failures = []
    for record in event.get("Records", []):
        msg_id = record["messageId"]
        try:
            parsed = StravaEvent.model_validate(json.loads(record["body"]))
            result = process_event(parsed, storage, strava)
            logger.info("Message %s: %s", msg_id, result)
        except Exception:
            logger.exception("Message %s failed", msg_id)
            failures.append({"itemIdentifier": msg_id})
    return {"batchItemFailures": failures}
