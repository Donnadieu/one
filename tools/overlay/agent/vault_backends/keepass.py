"""KeePass (KeePassXC) logins as a vault backend (``keepassxc-cli``).

Config (``vault.keepass`` in config.yaml):
  database: ~/path/to/file.kdbx      (required)
  key_file: ~/path/to/file.keyx      (optional)
  keychain_service: elias-kdbx       (optional: master password kept in the macOS Keychain,
  keychain_account: elias             so the person never has to type it again)

Without a Keychain item the backend is locked until the surface prompts for the master
password (same as 1Password/Bitwarden). The master password is fed on stdin only, held in
process memory for the idle TTL, never written anywhere. Listing exports the database as
CSV in-process and keeps metadata only; a password is read one entry at a time at fill time.
"""

from __future__ import annotations

import base64
import csv
import io
import os
import re
import shutil
import subprocess
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

from agent.vault_backends import unlock as _unlock
from agent.vault_backends.base import LoginBackend, UnlockRequired
from agent.vault_store import VaultItemMeta, normalize_origin

_TIMEOUT = 60.0
_APP_CLI = "/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli"


def find_cli(cfg: Optional[dict] = None) -> Optional[str]:
    explicit = str((cfg or {}).get("binary_path") or "")
    for c in (explicit, _APP_CLI, shutil.which("keepassxc-cli") or ""):
        if c and Path(c).is_file():
            return c
    return None



_SHORT_SUFFIXES = ("co.uk", "com.au", "co.jp", "com.br", "co.nz", "com.mx", "co.in")
_SIGN_IN_LABELS = ("", "www", "accounts", "login", "signin", "auth", "account", "id")


def sign_in_origins(origin: str) -> tuple:
    """The saved origin first, then the sign-in hosts of the same site (https only, same port rules as the
    saved one): https://google.com -> also https://www.google.com, https://accounts.google.com, ...
    An IP address or localhost keeps only itself."""
    try:
        scheme, rest = origin.split("://", 1)
    except ValueError:
        return (origin,)
    host, _, port = rest.partition(":")
    labels = host.lower().split(".")
    if scheme != "https" or port or len(labels) < 2 or all(x.isdigit() for x in labels):
        return (origin,)
    keep = 3 if ".".join(labels[-2:]) in _SHORT_SUFFIXES else 2
    site = ".".join(labels[-keep:])
    out = [origin] + [f"https://{(lab + '.') if lab else ''}{site}" for lab in _SIGN_IN_LABELS]
    return tuple(dict.fromkeys(out))


# Cards (Dec 9 2026): Omar's phone app (KeePassDX) saves a card from its "Credit card" template: Number, CVV and
# Card holder fields, the card's expiry as the entry's own expiry date, and no URL. The CSV export carries none of
# those fields, so cards are read from the XML export: kind "payment", labelled with the brand and last 4 only.
# A card without a URL stays bound to no site, so Hermes fills it nowhere until it has one (its own rule for cards).
_NUMBER_KEYS = {"number", "card number", "cardnumber", "card_number", "cc number", "credit card number"}
_CVC_KEYS = {"cvv", "cvc", "cvv2", "cvc2", "csc", "security code"}
_HOLDER_KEYS = {"card holder", "cardholder", "cardholder name", "card holder name", "name on card"}
_EXPIRY_KEYS = {"expiry", "expiry date", "expiration", "expiration date", "exp", "exp date", "valid thru"}
_KP_EPOCH = datetime(1, 1, 1, tzinfo=timezone.utc)
_NO_UUID = "AAAAAAAAAAAAAAAAAAAAAA=="


def _luhn(d: str) -> bool:
    total = 0
    for i, c in enumerate(reversed(d)):
        n = int(c) * (2 if i % 2 else 1)
        total += n - 9 if n > 9 else n
    return total % 10 == 0


def card_brand(number: str) -> str:
    d = "".join(c for c in number if c.isdigit())
    n2, n3, n4 = int(d[:2] or 0), int(d[:3] or 0), int(d[:4] or 0)
    if n2 in (34, 37):
        return "Amex"
    if d[:1] == "4":
        return "Visa"
    if 51 <= n2 <= 55 or 2221 <= n4 <= 2720:
        return "Mastercard"
    if n4 == 6011 or n2 == 65 or 644 <= n3 <= 649:
        return "Discover"
    if 3528 <= n4 <= 3589:
        return "JCB"
    if n2 in (36, 38, 39) or 300 <= n3 <= 305:
        return "Diners Club"
    return "Card"


def _field(strings: dict, keys: set) -> str:
    return next((v.strip() for k, v in strings.items() if k.strip().lower() in keys and v.strip()), "")


def _card_number(strings: dict) -> str:
    d = "".join(c for c in _field(strings, _NUMBER_KEYS) if c.isdigit())
    return d if 12 <= len(d) <= 19 and _luhn(d) else ""


def _kp_time(text: str) -> Optional[datetime]:
    text = (text or "").strip()
    try:
        if "-" in text and ":" in text:  # KDBX 3 writes ISO times
            dt = datetime.fromisoformat(text.replace("Z", "+00:00"))
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        return _KP_EPOCH + timedelta(seconds=int.from_bytes(base64.b64decode(text), "little")) if text else None
    except Exception:  # never echo the value
        return None


def _card_expiry(strings: dict, times) -> tuple:
    m = re.fullmatch(r"(\d{1,2})\s*[/.\- ]\s*(\d{4}|\d{2})", _field(strings, _EXPIRY_KEYS))
    if m and 1 <= int(m.group(1)) <= 12:
        return m.group(1).zfill(2), m.group(2) if len(m.group(2)) == 4 else "20" + m.group(2)
    if times is not None and (times.findtext("Expires") or "").strip().lower() == "true":
        dt = _kp_time(times.findtext("ExpiryTime") or "")
        if dt:
            # The phone stores the 1st of the month at local midnight: shifting 12 hours lands on that 1st
            # from any time zone (New York's midnight is 04:00 UTC on the 1st, Sydney's is 14:00 UTC the day before).
            dt += timedelta(hours=12)
            return f"{dt.month:02d}", str(dt.year)
    return "", ""


def _live_entries(xml_text: str) -> list:
    """(path, strings, times) of every entry outside the recycle bin and the phone's template group. History
    copies sit under each entry's own <History>, so only the live versions are read."""
    root = ET.fromstring(xml_text)
    skip = {root.findtext("Meta/RecycleBinUUID") or "", root.findtext("Meta/EntryTemplatesGroup") or ""} - {"", _NO_UUID}
    out: list = []

    def walk(group, names):
        for e in group.findall("Entry"):
            strings = {s.findtext("Key") or "": s.findtext("Value") or "" for s in e.findall("String")}
            if strings.get("Title"):
                out.append(("/".join(names + [strings["Title"]]), strings, e.find("Times")))
        for g in group.findall("Group"):
            if (g.findtext("UUID") or "") in skip or (not names and g.findtext("Name") == "Recycle Bin"):
                continue
            walk(g, names + [g.findtext("Name") or ""])

    top = root.find("Root/Group")
    if top is not None:
        walk(top, [])
    return out


def card_items(xml_text: str) -> list:
    """Every card in an XML export, metadata only: path, title, brand, last 4, URL, created."""
    out = []
    for path, strings, times in _live_entries(xml_text):
        number = _card_number(strings)
        if number:
            created = _kp_time(times.findtext("CreationTime") or "") if times is not None else None
            out.append({"path": path, "title": strings["Title"].strip(), "brand": card_brand(number),
                        "last4": number[-4:], "url": (strings.get("URL") or "").strip(),
                        "created": created.isoformat() if created else ""})
        strings.clear()
    return out


def card_secret(xml_text: str, path: str) -> dict:
    """The fill payload of one card (PAYMENT_FIELDS names); {} when that path holds no card."""
    secret: dict = {}
    for p, strings, times in _live_entries(xml_text):
        if p == path and not secret:
            number = _card_number(strings)
            if number:
                month, year = _card_expiry(strings, times)
                secret = {"card_number": number, "cvc": _field(strings, _CVC_KEYS),
                          "cardholder_name": _field(strings, _HOLDER_KEYS), "exp_month": month, "exp_year": year}
        strings.clear()
    return {k: v for k, v in secret.items() if v}


class KeePassLoginBackend(LoginBackend):
    name = "keepass"
    display_name = "KeePass"
    prefix = "kp:"
    needs_unlock = True

    def __init__(self, cfg: Optional[dict] = None):
        self.cfg = cfg or {}
        self._cache: Optional[list[VaultItemMeta]] = None

    # -- paths / secrets -------------------------------------------------
    def _db(self) -> str:
        return os.path.expanduser(str(self.cfg.get("database") or ""))

    def _key_args(self) -> list[str]:
        k = os.path.expanduser(str(self.cfg.get("key_file") or ""))
        return ["-k", k] if k else []

    def _keychain_master(self) -> Optional[str]:
        svc = str(self.cfg.get("keychain_service") or "")
        if not svc:
            return None
        argv = ["security", "find-generic-password", "-s", svc, "-w"]
        acct = str(self.cfg.get("keychain_account") or "")
        if acct:
            argv[2:2] = ["-a", acct]
        r = subprocess.run(argv, capture_output=True, text=True, timeout=15)
        return r.stdout.rstrip("\n") if r.returncode == 0 and r.stdout else None

    def _master(self) -> str:
        m = _unlock.get_session_token(self.name)
        if m:
            return m
        m = self._keychain_master()
        if m:
            _unlock.store_session_token(self.name, m, _unlock.begin_unlock(self.name))
            return m
        raise UnlockRequired(self)

    def is_unlocked(self) -> bool:
        if _unlock.is_unlocked(self.name):
            return True
        try:
            self._master()
            return True
        except UnlockRequired:
            return False

    def unlock(self, master_password: str) -> None:
        generation = _unlock.begin_unlock(self.name)
        r = self._cli_raw(["db-info"], master_password)
        if r.returncode != 0:
            raise RuntimeError("KeePass unlock failed: wrong master password or key file")
        if not _unlock.store_session_token(self.name, master_password, generation):
            raise RuntimeError("KeePass was locked while unlocking; try again")

    # -- cli -------------------------------------------------------------
    def _cli_raw(self, args: list[str], master: str) -> subprocess.CompletedProcess:
        cli = find_cli(self.cfg)
        if not cli:
            raise RuntimeError("KeePassXC isn't installed")
        argv = [cli, args[0], "-q", *self._key_args(), self._db(), *args[1:]]
        try:
            return subprocess.run(argv, input=master + "\n", capture_output=True, text=True,
                                  encoding="utf-8", errors="replace", timeout=_TIMEOUT, check=False)
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError("keepassxc-cli timed out") from exc

    def _cli(self, *args: str) -> str:
        r = self._cli_raw(list(args), self._master())
        if r.returncode != 0:
            raise RuntimeError(f"keepassxc-cli {args[0]} failed: {(r.stderr or '').strip()[:200]}")
        return r.stdout or ""

    # -- listing ---------------------------------------------------------
    # Nov 20 2026: the Google entry is saved for google.com, but Google asks for the password on
    # accounts.google.com, so fill found no tab on its one origin, fell back to a blank tab and said
    # "Could not determine the current page origin". Each entry may fill its own site's sign-in hosts
    # too (same registrable domain only, never a parent or another company): see sign_in_origins.
    def list_items(self) -> list[VaultItemMeta]:
        if not self.is_unlocked():
            return []
        if self._cache is not None:
            return self._cache
        raw = self._cli("export", "-f", "csv")
        cards = self._cards()
        card_paths = {c["path"] for c in cards}
        out: list[VaultItemMeta] = []
        for row in csv.DictReader(io.StringIO(raw)):
            row.pop("Password", None)            # metadata only from here on
            row.pop("Notes", None)
            group = (row.get("Group") or "").split("/", 1)
            path = ((group[1] + "/") if len(group) > 1 and group[1] else "") + (row.get("Title") or "")
            if not path or path.startswith("Recycle Bin") or path in card_paths:
                continue
            url = (row.get("URL") or "").strip()
            if url and "://" not in url:
                url = "https://" + url
            try:
                origin = normalize_origin(url) if url else None
            except Exception:
                origin = None
            if not origin:
                continue
            user = (row.get("Username") or "").strip() or None
            out.append(VaultItemMeta(
                id=f"{self.prefix}{path}", kind="login", label=row.get("Title") or path, origin=origin,
                created_at=row.get("Created") or "", identifier_type="username" if user else None,
                identifier=user, has_otp=bool((row.get("TOTP") or "").strip()), allowed_origins=sign_in_origins(origin)))
            row.clear()
        del raw
        for c in cards:
            try:
                origin = normalize_origin(c["url"] if "://" in c["url"] else "https://" + c["url"]) if c["url"] else None
            except Exception:
                origin = None
            out.append(VaultItemMeta(
                id=f"{self.prefix}{c['path']}", kind="payment", label=f"{c['title']} ({c['brand']} ending {c['last4']})",
                origin=origin, created_at=c["created"], allowed_origins=(origin,) if origin else ()))
        self._cache = out
        return out

    def _cards(self) -> list:
        try:
            return card_items(self._cli("export", "-f", "xml"))
        except Exception:  # cards are extra: a failure here never hides the logins
            return []

    def get_meta(self, handle: str) -> Optional[VaultItemMeta]:
        return next((m for m in self.list_items() if m.id == handle), None)

    def resolve_secret(self, handle: str) -> dict[str, str]:
        meta = self.get_meta(handle)
        if meta is None or meta.kind != "payment":
            return super().resolve_secret(handle)
        secret = card_secret(self._cli("export", "-f", "xml"), handle[len(self.prefix):])
        if "card_number" not in secret:
            raise RuntimeError("That KeePass card has no card number any more")
        return secret

    def resolve_password(self, handle: str) -> str:
        return self._cli("show", "-s", "-a", "Password", handle[len(self.prefix):]).rstrip("\r\n")

    def resolve_otp(self, handle: str) -> Optional[str]:
        try:
            code = self._cli("show", "-t", handle[len(self.prefix):]).strip()
        except Exception:
            return None
        return code if code.isdigit() else None
