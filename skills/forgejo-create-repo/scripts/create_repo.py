#!/usr/bin/env python3
"""Create an empty private repository on a configured Forgejo instance."""

import argparse
import http.client
import json
import os
import re
import subprocess
import sys
from urllib.parse import urlsplit


API_PATH = "/api/v1/user/repos"


def load_host():
    host = os.environ.get("FORGEJO_HOST", "").strip().lower()
    if not re.fullmatch(r"[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?", host):
        raise ValueError("Set FORGEJO_HOST to your Forgejo hostname, for example forgejo.example.com.")
    return host


def load_token(host):
    token = os.environ.get("FORGEJO_TOKEN", "").strip()
    if token:
        return token

    env = {**os.environ, "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": ""}
    try:
        result = subprocess.run(
            ["git", "-c", "core.askPass=", "-c", "credential.interactive=false", "credential", "fill"],
            input=f"protocol=https\nhost={host}\n\n",
            env=env,
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        result = None

    if result and result.returncode == 0:
        fields = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
        token = fields.get("password", "")
        if token:
            return token

    raise ValueError(f"Provide a Forgejo token through FORGEJO_TOKEN or Git's credential helper for {host}.")


def verify_repository(data, host):
    if not isinstance(data, dict) or data.get("private") is not True or data.get("empty") is not True:
        raise ValueError("Forgejo returned unexpected repository metadata. Check the server before retrying.")

    for field in ("html_url", "clone_url"):
        url = data.get(field)
        parts = urlsplit(url) if isinstance(url, str) else None
        if not parts or parts.scheme != "https" or parts.netloc != host or parts.query or parts.fragment:
            raise ValueError("Forgejo returned an unexpected repository URL. Check the server before retrying.")

    return {field: data[field] for field in ("html_url", "clone_url")}


def create_repository(name, token, host):
    connection = http.client.HTTPSConnection(host, timeout=15)
    try:
        connection.request(
            "POST",
            API_PATH,
            body=json.dumps({"name": name, "private": True, "auto_init": False}),
            headers={"Authorization": f"token {token}", "Content-Type": "application/json"},
        )
        response = connection.getresponse()
        if response.status == 409:
            raise ValueError("A repository with that name already exists. Verify it before connecting.")
        if response.status in (401, 403):
            raise ValueError("Forgejo denied the request. Check the token and its write:repository scope.")
        if response.status in (400, 422):
            raise ValueError("Forgejo rejected the repository name or settings.")
        if response.status != 201:
            raise ValueError(f"Forgejo returned HTTP {response.status}. Check the server before retrying.")
        try:
            data = json.load(response)
        except (json.JSONDecodeError, UnicodeError):
            raise ValueError("Forgejo returned unreadable repository metadata. Check the server before retrying.") from None
        return verify_repository(data, host)
    except (OSError, http.client.HTTPException):
        raise ValueError("Could not confirm creation over HTTPS. Check the server before retrying.") from None
    finally:
        connection.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name", help="repository name in the token owner's personal namespace")
    args = parser.parse_args()
    try:
        if not args.name.strip():
            raise ValueError("Provide a non-empty repository name.")
        host = load_host()
        token = load_token(host)
        if not token.isascii() or not token.isalnum():
            raise ValueError("Use a Forgejo access token as the HTTPS credential.")
        print(json.dumps(create_repository(args.name, token, host)))
    except ValueError as error:
        print(f"Forgejo: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
