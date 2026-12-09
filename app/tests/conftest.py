import json

import boto3
import pytest
from moto import mock_aws

from triengine import secrets
from triengine.config import get_settings

REGION = "us-east-2"


@pytest.fixture(autouse=True)
def aws(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", REGION)
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "testing")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "testing")
    monkeypatch.delenv("AWS_PROFILE", raising=False)
    with mock_aws():
        sqs = boto3.client("sqs")
        queue_url = sqs.create_queue(QueueName="triengine-events")["QueueUrl"]
        boto3.client("s3").create_bucket(
            Bucket="raw-bucket", CreateBucketConfiguration={"LocationConstraint": REGION}
        )
        boto3.client("dynamodb").create_table(
            TableName="activities",
            BillingMode="PAY_PER_REQUEST",
            AttributeDefinitions=[
                {"AttributeName": "athlete_id", "AttributeType": "N"},
                {"AttributeName": "activity_id", "AttributeType": "N"},
            ],
            KeySchema=[
                {"AttributeName": "athlete_id", "KeyType": "HASH"},
                {"AttributeName": "activity_id", "KeyType": "RANGE"},
            ],
        )
        sm = boto3.client("secretsmanager")
        sm.create_secret(
            Name="webhook",
            SecretString=json.dumps(
                {"verify_token": "tok", "subscription_id": 42, "athlete_id": 7}
            ),
        )
        sm.create_secret(
            Name="oauth",
            SecretString=json.dumps(
                {
                    "client_id": "1",
                    "client_secret": "cs",
                    "access_token": "old",
                    "refresh_token": "r1",
                    "expires_at": 0,
                }
            ),
        )
        monkeypatch.setenv("QUEUE_URL", queue_url)
        monkeypatch.setenv("WEBHOOK_SECRET_ID", "webhook")
        monkeypatch.setenv("OAUTH_SECRET_ID", "oauth")
        monkeypatch.setenv("RAW_BUCKET", "raw-bucket")
        monkeypatch.setenv("TABLE_NAME", "activities")
        get_settings.cache_clear()
        secrets.clear_cache()
        yield {"queue_url": queue_url}
        get_settings.cache_clear()
        secrets.clear_cache()
