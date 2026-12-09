import json

import boto3
import httpx
import respx

from triengine import worker
from triengine.storage import raw_key

ACTIVITY = {
    "id": 1001,
    "name": "Brick: bike",
    "sport_type": "Ride",
    "start_date": "2026-12-06T14:00:00Z",
    "elapsed_time": 3600,
    "moving_time": 3500,
    "distance": 30000.5,
    "average_heartrate": 140.2,
    "start_latlng": [41.5, -81.6],
    "map": {"summary_polyline": "secret"},
}
STREAMS = {"time": {"data": [0, 1, 2]}, "heartrate": {"data": [120, 121, 122]}}


def sqs_event(*bodies):
    return {
        "Records": [{"messageId": f"m{i}", "body": json.dumps(b)} for i, b in enumerate(bodies)]
    }


def strava_event(**kw):
    base = {
        "object_type": "activity",
        "object_id": 1001,
        "aspect_type": "create",
        "owner_id": 7,
        "subscription_id": 42,
        "event_time": 1765300000,
    }
    return {**base, **kw}


def reset():
    worker._storage = None
    worker._strava = None


@respx.mock
def test_create_stores_raw_and_summary_and_refreshes_token():
    reset()
    refresh = respx.post("https://www.strava.com/oauth/token").mock(
        return_value=httpx.Response(
            200, json={"access_token": "new", "refresh_token": "r2", "expires_at": 9999999999}
        )
    )
    act = respx.get("https://www.strava.com/api/v3/activities/1001").mock(
        return_value=httpx.Response(200, json=ACTIVITY)
    )
    respx.get("https://www.strava.com/api/v3/activities/1001/streams").mock(
        return_value=httpx.Response(200, json=STREAMS)
    )

    out = worker.handler(sqs_event(strava_event()), None)

    assert out == {"batchItemFailures": []}
    assert refresh.call_count == 1
    assert act.calls[0].request.headers["Authorization"] == "Bearer new"

    # Refreshed tokens were written back to Secrets Manager.
    stored = json.loads(
        boto3.client("secretsmanager").get_secret_value(SecretId="oauth")["SecretString"]
    )
    assert stored["refresh_token"] == "r2"

    obj = boto3.client("s3").get_object(Bucket="raw-bucket", Key=raw_key(7, 1001))
    raw = json.loads(obj["Body"].read())
    assert raw["streams"] == STREAMS
    assert "start_latlng" not in raw["activity"] and "map" not in raw["activity"]

    item = (
        boto3.resource("dynamodb")
        .Table("activities")
        .get_item(Key={"athlete_id": 7, "activity_id": 1001})["Item"]
    )
    assert item["sport_type"] == "Ride"
    assert item["brick_status"] == "pending"
    assert "start_latlng" not in item


@respx.mock
def test_rate_limit_reports_only_that_message_as_failed():
    reset()
    respx.post("https://www.strava.com/oauth/token").mock(
        return_value=httpx.Response(
            200, json={"access_token": "new", "refresh_token": "r2", "expires_at": 9999999999}
        )
    )
    respx.get("https://www.strava.com/api/v3/activities/1001").mock(
        return_value=httpx.Response(429)
    )

    out = worker.handler(
        sqs_event(
            strava_event(),
            strava_event(
                object_type="athlete",
                object_id=7,
                aspect_type="update",
                updates={"authorized": "false"},
            ),
        ),
        None,
    )
    assert out == {"batchItemFailures": [{"itemIdentifier": "m0"}]}


@respx.mock
def test_not_found_is_not_retried():
    reset()
    respx.post("https://www.strava.com/oauth/token").mock(
        return_value=httpx.Response(
            200, json={"access_token": "new", "refresh_token": "r2", "expires_at": 9999999999}
        )
    )
    respx.get("https://www.strava.com/api/v3/activities/1001").mock(
        return_value=httpx.Response(404)
    )
    assert worker.handler(sqs_event(strava_event()), None) == {"batchItemFailures": []}


def test_delete_removes_item_and_object():
    reset()
    table = boto3.resource("dynamodb").Table("activities")
    table.put_item(Item={"athlete_id": 7, "activity_id": 1001})
    boto3.client("s3").put_object(Bucket="raw-bucket", Key=raw_key(7, 1001), Body=b"{}")

    out = worker.handler(sqs_event(strava_event(aspect_type="delete")), None)

    assert out == {"batchItemFailures": []}
    assert "Item" not in table.get_item(Key={"athlete_id": 7, "activity_id": 1001})


def test_garbage_message_fails():
    reset()
    out = worker.handler({"Records": [{"messageId": "x", "body": "not json"}]}, None)
    assert out == {"batchItemFailures": [{"itemIdentifier": "x"}]}
