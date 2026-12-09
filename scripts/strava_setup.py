"""One-time Strava setup: store OAuth tokens and create the webhook subscription.

Run from the repo root with the app's dev dependencies installed:

  python scripts/strava_setup.py auth        # OAuth: stores tokens + a verify token
  python scripts/strava_setup.py subscribe   # registers the webhook callback URL
  python scripts/strava_setup.py status      # shows the current subscription

Secrets go straight from Strava into Secrets Manager. Nothing is written to
disk, and nothing passes through Terraform state.

Environment:
  AWS_PROFILE           default "triengine-tf"
  STRAVA_CLIENT_ID      from https://www.strava.com/settings/api
  STRAVA_CLIENT_SECRET  same page (prompted for if unset)
"""

import argparse
import getpass
import json
import os
import secrets
import subprocess
import sys
import urllib.parse

import boto3
import httpx

WEBHOOK_SECRET = "triengine/strava-webhook"  # noqa: S105 (secret name)
OAUTH_SECRET = "triengine/strava-oauth"  # noqa: S105 (secret name)
STRAVA = "https://www.strava.com"


def sm():
    session = boto3.Session(
        profile_name=os.environ.get("AWS_PROFILE", "triengine-tf"), region_name="us-east-2"
    )
    return session.client("secretsmanager")


def read_secret(client, name: str) -> dict:
    """Current value of a secret, or {} if it has no value yet.

    A secret Terraform just created has no version, so GetSecretValue raises
    ResourceNotFoundException for it too.
    """
    try:
        return json.loads(client.get_secret_value(SecretId=name)["SecretString"])
    except client.exceptions.ResourceNotFoundException:
        return {}


def client_creds() -> tuple[str, str]:
    cid = os.environ.get("STRAVA_CLIENT_ID") or input("Strava client ID: ").strip()
    cs = os.environ.get("STRAVA_CLIENT_SECRET") or getpass.getpass(
        "Strava client secret: "
    )
    return cid, cs


def cmd_auth(_args) -> None:
    cid, cs = client_creds()
    url = f"{STRAVA}/oauth/authorize?" + urllib.parse.urlencode(
        {
            "client_id": cid,
            "response_type": "code",
            "redirect_uri": "http://localhost/exchange_token",
            "approval_prompt": "force",
            "scope": "read,activity:read_all",
        }
    )
    print("\n1. Open this URL, sign in and click Authorize:\n\n  " + url)
    print(
        "\n2. The browser lands on a localhost page that fails to load. That's expected."
        "\n   Copy the whole address from the address bar and paste it here."
    )
    redirected = input("\nRedirected URL: ").strip()
    query = urllib.parse.parse_qs(urllib.parse.urlparse(redirected).query)
    if "code" not in query:
        sys.exit(f"No code in that URL: {query.get('error', query)}")
    scope = query.get("scope", [""])[0]
    if "activity:read_all" not in scope:
        print(
            "Warning: activity:read_all wasn't granted; private activities will be skipped."
        )

    resp = httpx.post(
        f"{STRAVA}/oauth/token",
        data={
            "client_id": cid,
            "client_secret": cs,
            "code": query["code"][0],
            "grant_type": "authorization_code",
        },
        timeout=15,
    )
    resp.raise_for_status()
    body = resp.json()
    athlete_id = body["athlete"]["id"]

    client = sm()
    client.put_secret_value(
        SecretId=OAUTH_SECRET,
        SecretString=json.dumps(
            {
                "client_id": cid,
                "client_secret": cs,
                "access_token": body["access_token"],
                "refresh_token": body["refresh_token"],
                "expires_at": body["expires_at"],
            }
        ),
    )
    webhook = read_secret(client, WEBHOOK_SECRET)
    webhook.setdefault("verify_token", secrets.token_urlsafe(24))
    webhook["athlete_id"] = athlete_id
    client.put_secret_value(SecretId=WEBHOOK_SECRET, SecretString=json.dumps(webhook))
    print(
        f"\nStored tokens for athlete {athlete_id} in {OAUTH_SECRET} and {WEBHOOK_SECRET}."
    )


def callback_url() -> str:
    out = subprocess.run(  # noqa: S603
        ["terraform", "-chdir=infra/app", "output", "-raw", "webhook_url"],  # noqa: S607
        capture_output=True,
        text=True,
        check=True,
    )
    return out.stdout.strip()


def cmd_subscribe(args) -> None:
    client = sm()
    oauth = read_secret(client, OAUTH_SECRET)
    webhook = read_secret(client, WEBHOOK_SECRET)
    if not oauth or "verify_token" not in webhook:
        sys.exit("Run `auth` first.")
    url = args.callback_url or callback_url()
    print(f"Subscribing {url} (Strava calls it now to check the verify token)...")
    resp = httpx.post(
        f"{STRAVA}/api/v3/push_subscriptions",
        data={
            "client_id": oauth["client_id"],
            "client_secret": oauth["client_secret"],
            "callback_url": url,
            "verify_token": webhook["verify_token"],
        },
        timeout=30,
    )
    if resp.status_code >= 400:
        sys.exit(f"Strava said {resp.status_code}: {resp.text}")
    webhook["subscription_id"] = resp.json()["id"]
    client.put_secret_value(SecretId=WEBHOOK_SECRET, SecretString=json.dumps(webhook))
    print(f"Subscribed. subscription_id {webhook['subscription_id']} stored.")


def cmd_status(_args) -> None:
    oauth = read_secret(sm(), OAUTH_SECRET)
    resp = httpx.get(
        f"{STRAVA}/api/v3/push_subscriptions",
        params={
            "client_id": oauth["client_id"],
            "client_secret": oauth["client_secret"],
        },
        timeout=15,
    )
    print(resp.status_code, json.dumps(resp.json(), indent=2))


def cmd_unsubscribe(_args) -> None:
    client = sm()
    oauth = read_secret(client, OAUTH_SECRET)
    webhook = read_secret(client, WEBHOOK_SECRET)
    sub_id = webhook.get("subscription_id")
    if not sub_id:
        sys.exit("No subscription_id stored.")
    resp = httpx.delete(
        f"{STRAVA}/api/v3/push_subscriptions/{sub_id}",
        params={
            "client_id": oauth["client_id"],
            "client_secret": oauth["client_secret"],
        },
        timeout=15,
    )
    print(resp.status_code, resp.text)
    if resp.status_code in (204, 404):
        webhook.pop("subscription_id")
        client.put_secret_value(
            SecretId=WEBHOOK_SECRET, SecretString=json.dumps(webhook)
        )


def main() -> None:
    p = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawTextHelpFormatter
    )
    sub = p.add_subparsers(required=True)
    sub.add_parser("auth").set_defaults(fn=cmd_auth)
    s = sub.add_parser("subscribe")
    s.add_argument("--callback-url", help="Default: terraform output webhook_url")
    s.set_defaults(fn=cmd_subscribe)
    sub.add_parser("status").set_defaults(fn=cmd_status)
    sub.add_parser("unsubscribe").set_defaults(fn=cmd_unsubscribe)
    args = p.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
