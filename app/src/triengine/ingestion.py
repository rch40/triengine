"""Ingestion Lambda: the Strava webhook endpoint behind API Gateway.

Strava needs a 200 within two seconds, so this function only validates the
request and drops it on SQS. All slow work (Strava API calls, S3, DynamoDB)
happens in the worker. That split is the core pattern of the pipeline.
"""

import hmac
import logging

import boto3
from fastapi import FastAPI, HTTPException, Query
from mangum import Mangum

from triengine import secrets
from triengine.config import get_settings
from triengine.models import StravaEvent

logger = logging.getLogger()
logger.setLevel(logging.INFO)

app = FastAPI(title="TriEngine ingestion", docs_url=None, redoc_url=None, openapi_url=None)
_sqs = None


def _sqs_client():
    global _sqs
    if _sqs is None:
        _sqs = boto3.client("sqs")
    return _sqs


def _webhook_config() -> dict:
    s = get_settings()
    return secrets.get_json(s.webhook_secret_id, s.secret_cache_seconds)


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


@app.get("/webhook")
def validate_subscription(
    mode: str = Query(alias="hub.mode"),
    challenge: str = Query(alias="hub.challenge"),
    verify_token: str = Query(alias="hub.verify_token"),
) -> dict:
    """Strava calls this once when you create the webhook subscription."""
    expected = _webhook_config().get("verify_token", "")
    # compare_digest takes the same time whether or not the strings match,
    # so the token can't be guessed by timing responses.
    if mode != "subscribe" or not expected or not hmac.compare_digest(verify_token, expected):
        raise HTTPException(status_code=403, detail="verification failed")
    return {"hub.challenge": challenge}


@app.post("/webhook")
def receive_event(event: StravaEvent) -> dict:
    cfg = _webhook_config()
    # Strava doesn't sign webhook events, so reject anything that doesn't match
    # our own subscription and athlete. Both checks are skipped until the
    # values are stored in the secret (right after you subscribe).
    sub_id = cfg.get("subscription_id")
    if sub_id and int(sub_id) != event.subscription_id:
        logger.warning("Rejected event for subscription %s", event.subscription_id)
        raise HTTPException(status_code=403, detail="unknown subscription")
    athlete_id = cfg.get("athlete_id")
    if athlete_id and int(athlete_id) != event.owner_id:
        logger.warning("Rejected event for athlete %s", event.owner_id)
        raise HTTPException(status_code=403, detail="unknown athlete")

    _sqs_client().send_message(
        QueueUrl=get_settings().queue_url,
        MessageBody=event.model_dump_json(),
        MessageAttributes={
            "object_type": {"DataType": "String", "StringValue": event.object_type},
            "aspect_type": {"DataType": "String", "StringValue": event.aspect_type},
        },
    )
    logger.info("Queued %s %s %s", event.object_type, event.aspect_type, event.object_id)
    return {"status": "queued"}


# API Gateway (HTTP API, payload v2) -> Mangum -> FastAPI.
handler = Mangum(app, lifespan="off")
