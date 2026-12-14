#!/usr/bin/env python3
"""Clears a Jellyfin user's saved playback position on the named films, so a tour plays them from the start.

    python3 jellyfin_reset.py https://demo.jellyfin.org/stable demo "Jungle Book"

Demo servers share one account among all their visitors, any of whom can leave a film part-watched; the
app then resumes it there, and two tours of the same scenario show different scenes. Signs in with an
empty password, sets each named film's position to 0, reads it back and signs out. Only the named films
change: every other position stays, since it decides which rows the app's home screen shows. Exits 1 if a
film is missing or keeps a position.
"""
import json
import sys
import urllib.parse
import urllib.request
import uuid

TIMEOUT_S: float = 20


def main() -> None:
    server, username, names = sys.argv[1].rstrip("/"), sys.argv[2], sys.argv[3:]
    auth = f'MediaBrowser Client="session-replay-eval", Device="eval", DeviceId="session-replay-eval-{uuid.uuid4().hex[:8]}", Version="1"'

    def call(method: str, path: str, token: str | None = None, body: dict | None = None) -> object:
        request = urllib.request.Request(server + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                         headers={"Authorization": auth + (f', Token="{token}"' if token else ""), "Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=TIMEOUT_S) as response:
            text = response.read()
        return json.loads(text) if text else None

    session = call("POST", "/Users/AuthenticateByName", body={"Username": username, "Pw": ""})
    token, user_id = session["AccessToken"], session["User"]["Id"]

    def film(name: str) -> dict | None:
        query = urllib.parse.urlencode({"userId": user_id, "searchTerm": name, "IncludeItemTypes": "Movie", "Recursive": "true", "Fields": "UserData"})
        return next((i for i in call("GET", f"/Items?{query}", token)["Items"] if i["Name"] == name), None)

    try:
        found = {name: film(name) for name in names}
        for item in found.values():
            if item:
                call("POST", f"/UserItems/{item['Id']}/UserData?userId={user_id}", token, {"PlaybackPositionTicks": 0})
        after = {name: film(name) for name in names}
    finally:
        call("POST", "/Sessions/Logout", token)
    seconds = lambda item: None if item is None else round(item["UserData"].get("PlaybackPositionTicks", 0) / 1e7)
    print(json.dumps({name: [seconds(found[name]), seconds(after[name])] for name in names}))
    if any(seconds(item) != 0 for item in after.values()):
        sys.exit(1)


if __name__ == "__main__":
    main()
