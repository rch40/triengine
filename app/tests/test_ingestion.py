import json

import boto3
import pytest
from fastapi.testclient import TestClient

from triengine import ingestion


@pytest.fixture
def client():
    ingestion._sqs = None
    return TestClient(ingestion.app)


def event(**overrides):
    body = {
        "object_type": "activity",
        "object_id": 1001,
        "aspect_type": "create",
        "owner_id": 7,
        "subscription_id": 42,
        "event_time": 1765300000,
        "updates": {},
    }
    body.update(overrides)
    return body


def test_validation_echoes_challenge(client):
    r = client.get(
        "/webhook",
        params={"hub.mode": "subscribe", "hub.challenge": "abc", "hub.verify_token": "tok"},
    )
    assert r.status_code == 200
    assert r.json() == {"hub.challenge": "abc"}


def test_validation_rejects_wrong_token(client):
    r = client.get(
        "/webhook",
        params={"hub.mode": "subscribe", "hub.challenge": "abc", "hub.verify_token": "nope"},
    )
    assert r.status_code == 403


def test_event_is_queued(client, aws):
    r = client.post("/webhook", json=event())
    assert r.status_code == 200
    msgs = boto3.client("sqs").receive_message(QueueUrl=aws["queue_url"])["Messages"]
    assert json.loads(msgs[0]["Body"])["object_id"] == 1001


@pytest.mark.parametrize("override", [{"subscription_id": 99}, {"owner_id": 8}])
def test_foreign_event_rejected(client, aws, override):
    r = client.post("/webhook", json=event(**override))
    assert r.status_code == 403
    assert "Messages" not in boto3.client("sqs").receive_message(QueueUrl=aws["queue_url"])


def test_malformed_event_rejected(client):
    assert client.post("/webhook", json={"hello": "world"}).status_code == 422


def test_lambda_handler_with_http_api_event():
    """Runs the real Mangum handler with an API Gateway HTTP API (v2) event."""
    ingestion._sqs = None
    apigw_event = {
        "version": "2.0",
        "routeKey": "GET /health",
        "rawPath": "/health",
        "rawQueryString": "",
        "headers": {"host": "example.execute-api.us-east-2.amazonaws.com"},
        "requestContext": {
            "http": {
                "method": "GET",
                "path": "/health",
                "sourceIp": "1.2.3.4",
                "protocol": "HTTP/1.1",
                "userAgent": "pytest",
            },
            "stage": "$default",
            "requestId": "id",
        },
        "isBase64Encoded": False,
    }

    class Ctx:
        aws_request_id = "req"

    resp = ingestion.handler(apigw_event, Ctx())
    assert resp["statusCode"] == 200
    assert json.loads(resp["body"]) == {"status": "ok"}
