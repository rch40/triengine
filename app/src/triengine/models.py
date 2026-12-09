"""Shape of a Strava webhook event.

https://developers.strava.com/docs/webhooks/
"""

from typing import Literal

from pydantic import BaseModel, ConfigDict


class StravaEvent(BaseModel):
    model_config = ConfigDict(extra="ignore")

    object_type: Literal["activity", "athlete"]
    object_id: int
    aspect_type: Literal["create", "update", "delete"]
    owner_id: int
    subscription_id: int
    event_time: int
    updates: dict[str, str | bool | int] = {}
