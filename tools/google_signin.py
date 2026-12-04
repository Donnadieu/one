"""One's "Sign in with Google": opens the browser, catches Google's answer on a local port,
saves the login where Hermes's google-workspace skill looks for it, prints the account's email.
Usage: google_signin.py <client_secret.json> <hermes_home>

Hermes owns the Google sign-in (its skill's key, scopes, token file and checks). The only thing this adds is the
browser step: Hermes's own `setup.py --auth-url` sends Google's answer to http://localhost:1 and asks the person to
copy that broken address into the chat; here a local port catches it. Scopes come from Hermes's setup.py when it's
there, and a person who allows only some of them (only Gmail, say) is still signed in with what they allowed.
"""
import json, os, sys
from google_auth_oauthlib.flow import InstalledAppFlow
from googleapiclient.discovery import build

SCOPES = [
    "https://www.googleapis.com/auth/gmail.readonly",
    "https://www.googleapis.com/auth/gmail.send",
    "https://www.googleapis.com/auth/gmail.modify",
    "https://www.googleapis.com/auth/calendar",
    "https://www.googleapis.com/auth/drive",
    "https://www.googleapis.com/auth/contacts.readonly",
    "https://www.googleapis.com/auth/spreadsheets",
    "https://www.googleapis.com/auth/documents",
]

secret, home = sys.argv[1], sys.argv[2]
skill = os.path.join(home, "skills", "productivity", "google-workspace", "scripts")
try:  # Hermes's own list, so the token is exactly what its skill expects
    sys.path.insert(0, skill)
    from setup import SCOPES as HERMES_SCOPES  # noqa: E402

    SCOPES = list(HERMES_SCOPES)
except Exception:
    pass
try:  # a skill that keeps one token per account (GOOGLE_ACCOUNT) leaves its single token alone
    per_account = "GOOGLE_ACCOUNT" in open(os.path.join(skill, "setup.py")).read()
except Exception:
    per_account = False

os.environ["OAUTHLIB_RELAX_TOKEN_SCOPE"] = "1"  # some boxes left unticked: keep what they allowed (as Hermes does)
flow = InstalledAppFlow.from_client_secrets_file(secret, SCOPES)
creds = flow.run_local_server(port=0, open_browser=True, timeout_seconds=600,
                              authorization_prompt_message="",
                              success_message="You're signed in. You can close this tab and go back to One.")
granted = set(getattr(creds, "granted_scopes", None) or creds.scopes or SCOPES)
email, subject = None, None
if any("gmail" in s for s in granted):
    gmail = build("gmail", "v1", credentials=creds, cache_discovery=False).users()
    email = gmail.getProfile(userId="me").execute()["emailAddress"].lower()
    # The check that it worked: read the newest message's subject (headers only), shown on the person's own screen.
    newest = gmail.messages().list(userId="me", maxResults=1, labelIds=["INBOX"]).execute().get("messages") or []
    if newest:
        head = gmail.messages().get(userId="me", id=newest[0]["id"], format="metadata", metadataHeaders=["Subject"]).execute()
        subject = next((h["value"] for h in head.get("payload", {}).get("headers", []) if h["name"].lower() == "subject"), "") or "(no subject)"
if not email and any("calendar" in s for s in granted):
    email = build("calendar", "v3", credentials=creds, cache_discovery=False).calendars().get(calendarId="primary").execute()["id"].lower()
if not email:
    sys.exit("Google sign-in finished, but neither Gmail nor Calendar was allowed.")
payload = json.loads(creds.to_json())
payload.setdefault("type", "authorized_user")  # Hermes's token shape (setup.py _normalize_authorized_user_payload)
payload["scopes"] = sorted(granted)  # only what they allowed, as Hermes stores it
single = os.path.join(home, "google_token.json")
os.makedirs(os.path.join(home, "google_tokens"), exist_ok=True)
os.chmod(os.path.join(home, "google_tokens"), 0o700)
try:  # Hermes 0.23's own writer: owner-only (0600) from the first byte, replaced atomically
    from pathlib import Path

    from _secure_storage import write_private_json  # noqa: E402
except Exception:
    write_private_json = None
for path in (os.path.join(home, "google_tokens", f"{email}.json"),) + ((single,) if not per_account or not os.path.exists(single) else ()):
    if write_private_json:
        write_private_json(Path(path), payload)
        continue
    with open(path, "w") as f:
        f.write(json.dumps(payload, indent=2))
    os.chmod(path, 0o600)
print(json.dumps({"email": email, "subject": subject}))
