"""S3 (raw streams) and DynamoDB (activity summaries)."""

import json
import time
from decimal import Decimal
from typing import Any

import boto3

# Fields kept from Strava's DetailedActivity. Map polylines and start/end
# coordinates are dropped on purpose (privacy).
SUMMARY_FIELDS = [
    "name",
    "sport_type",
    "type",
    "start_date",
    "start_date_local",
    "timezone",
    "elapsed_time",
    "moving_time",
    "distance",
    "total_elevation_gain",
    "average_speed",
    "average_heartrate",
    "max_heartrate",
    "average_watts",
    "weighted_average_watts",
    "device_watts",
    "has_heartrate",
    "trainer",
    "manual",
]
PRIVATE_FIELDS = {
    "map",
    "start_latlng",
    "end_latlng",
    "segment_efforts",
    "splits_metric",
    "splits_standard",
    "laps",
    "best_efforts",
    "photos",
}


def raw_key(athlete_id: int, activity_id: int) -> str:
    # Hive-style partitions (key=value) let Athena prune by athlete later.
    return f"raw/streams/athlete_id={athlete_id}/activity_id={activity_id}.json"


def _to_dynamo(value: Any) -> Any:
    # DynamoDB rejects Python floats; it wants Decimal.
    return json.loads(json.dumps(value), parse_float=Decimal)


class Storage:
    def __init__(self, bucket: str, table_name: str):
        self.bucket = bucket
        self.s3 = boto3.client("s3")
        self.table = boto3.resource("dynamodb").Table(table_name)

    def put_raw(self, athlete_id: int, activity_id: int, activity: dict, streams: dict) -> str:
        key = raw_key(athlete_id, activity_id)
        clean = {k: v for k, v in activity.items() if k not in PRIVATE_FIELDS}
        body = json.dumps({"activity": clean, "streams": streams}).encode()
        self.s3.put_object(Bucket=self.bucket, Key=key, Body=body, ContentType="application/json")
        return key

    def put_summary(self, athlete_id: int, activity: dict, s3_key: str) -> dict:
        item = {k: activity[k] for k in SUMMARY_FIELDS if activity.get(k) is not None}
        item.update(
            athlete_id=athlete_id,
            activity_id=int(activity["id"]),
            raw_s3_key=s3_key,
            ingested_at=int(time.time()),
            # Phase 2 fills these in.
            brick_status="pending",
        )
        item = _to_dynamo(item)
        # PutItem with the same key overwrites, so a retried or duplicate
        # message is harmless (the write is idempotent).
        self.table.put_item(Item=item)
        return item

    def delete_activity(self, athlete_id: int, activity_id: int) -> None:
        self.table.delete_item(Key={"athlete_id": athlete_id, "activity_id": activity_id})
        self.s3.delete_object(Bucket=self.bucket, Key=raw_key(athlete_id, activity_id))
