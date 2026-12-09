"""Minimal Strava API client with OAuth token refresh.

Tokens live in Secrets Manager as JSON:
  {"client_id", "client_secret", "access_token", "refresh_token", "expires_at"}
Strava access tokens last six hours. We refresh when one has less than five
minutes left and write the new pair back to the secret.
"""

import logging
import time
from typing import Any

import httpx

from triengine import secrets

logger = logging.getLogger()

API = "https://www.strava.com/api/v3"
TOKEN_URL = "https://www.strava.com/oauth/token"  # noqa: S105 (a URL, not a secret)
REFRESH_MARGIN_SECONDS = 300

# No latlng: GPS tracks can reveal where you live, and brick detection and
# decoupling don't need them.
STREAM_KEYS = [
    "time",
    "distance",
    "heartrate",
    "watts",
    "velocity_smooth",
    "cadence",
    "altitude",
    "grade_smooth",
    "moving",
]


class RateLimited(Exception):
    """Strava returned 429. The SQS message is retried later."""


class NotFound(Exception):
    """Activity is gone or private to us. Nothing to retry."""


class StravaClient:
    def __init__(self, oauth_secret_id: str, http: httpx.Client | None = None):
        self.oauth_secret_id = oauth_secret_id
        self.http = http or httpx.Client(timeout=10.0)

    def _access_token(self) -> str:
        tok = secrets.get_json(self.oauth_secret_id)
        if int(tok.get("expires_at", 0)) - time.time() > REFRESH_MARGIN_SECONDS:
            return tok["access_token"]

        logger.info("Refreshing Strava access token")
        resp = self.http.post(
            TOKEN_URL,
            data={
                "client_id": tok["client_id"],
                "client_secret": tok["client_secret"],
                "grant_type": "refresh_token",
                "refresh_token": tok["refresh_token"],
            },
        )
        resp.raise_for_status()
        body = resp.json()
        tok = {
            **tok,
            "access_token": body["access_token"],
            "refresh_token": body["refresh_token"],
            "expires_at": body["expires_at"],
        }
        secrets.put_json(self.oauth_secret_id, tok)
        return tok["access_token"]

    def _get(self, path: str, params: dict | None = None) -> Any:
        resp = self.http.get(
            f"{API}{path}",
            params=params,
            headers={"Authorization": f"Bearer {self._access_token()}"},
        )
        if resp.status_code == 429:
            raise RateLimited(resp.headers.get("X-RateLimit-Usage", ""))
        if resp.status_code == 404:
            raise NotFound(path)
        resp.raise_for_status()
        return resp.json()

    def get_activity(self, activity_id: int) -> dict:
        return self._get(f"/activities/{activity_id}")

    def get_streams(self, activity_id: int) -> dict:
        return self._get(
            f"/activities/{activity_id}/streams",
            params={"keys": ",".join(STREAM_KEYS), "key_by_type": "true"},
        )
