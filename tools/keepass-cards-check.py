"""Checks that a card saved in KeePass shows in browser_vault as a card (brand and last 4 only) and fills from KeePass.

Run: python3 tools/keepass-cards-check.py   (prints "keepass cards ok")

Dec 9 2026: Omar's phone app (KeePassDX) saved his "Platinum" card from its Credit card template: Number, CVV and
Card holder fields, the card's expiry as the entry's own expiry date, and no URL. The KeePass backend read only the
CSV export (none of those fields) and skipped every entry without a URL, so browser_vault list never showed a card.
Uses made-up test card numbers only; never reads a real vault.
"""

import base64
import csv
import importlib.util
import io
import sys
import types
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent


class Meta:
    def __init__(self, **kw):
        self.__dict__.update(kw)


class LoginBackend:
    def resolve_secret(self, handle):
        return {"password": self.resolve_password(handle)}


store = types.ModuleType("agent.vault_store")
store.VaultItemMeta = Meta
store.normalize_origin = lambda u: u.rstrip("/")
base = types.ModuleType("agent.vault_backends.base")
base.LoginBackend = LoginBackend
base.UnlockRequired = type("UnlockRequired", (Exception,), {})
vb = types.ModuleType("agent.vault_backends")
vb.unlock = types.ModuleType("agent.vault_backends.unlock")
sys.modules.update({"agent": types.ModuleType("agent"), "agent.vault_store": store, "agent.vault_backends": vb,
                    "agent.vault_backends.unlock": vb.unlock, "agent.vault_backends.base": base})
spec = importlib.util.spec_from_file_location("kp", HERE / "overlay/agent/vault_backends/keepass.py")
kp = importlib.util.module_from_spec(spec)
try:
    spec.loader.exec_module(kp)
except ImportError as e:  # a name the stand-ins above lack: say which
    print(f"keepass cards: can't load keepass.py here ({e})")
    sys.exit(1)
fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    fails += 0 if ok else 1


def kp_time(dt):
    secs = int((dt - datetime(1, 1, 1, tzinfo=timezone.utc)).total_seconds())
    return base64.b64encode(secs.to_bytes(8, "little")).decode()


def entry(title, strings, expiry=None):
    s = "".join(f"<String><Key>{k}</Key><Value>{v}</Value></String>" for k, v in {"Title": title, **strings}.items())
    times = (f"<Times><CreationTime>{kp_time(datetime(2026, 11, 26, tzinfo=timezone.utc))}</CreationTime>"
             f"<Expires>{'True' if expiry else 'False'}</Expires>"
             f"<ExpiryTime>{kp_time(expiry or datetime(2026, 11, 26, tzinfo=timezone.utc))}</ExpiryTime></Times>")
    hist = f"<History><Entry><UUID>h</UUID>{s}{times}</Entry></History>"
    return f"<Entry><UUID>u{abs(hash(title))}</UUID>{s}{times}{hist}</Entry>"


AUG_2029 = datetime(2029, 8, 1, 4, 0, tzinfo=timezone.utc)        # the 1st at midnight in New York (KeePassDX)
AUG_2029_EAST = datetime(2029, 7, 31, 14, 0, tzinfo=timezone.utc)  # the 1st at midnight in Sydney
card = {"Number": "3782 822463 10005", "CVV": "1234", "Card holder": "TEST PERSON", "PIN": "9999",
        "UserName": "", "Password": "", "URL": "", "_etm_template_uuid": "tpl"}
XML = f"""<KeePassFile><Meta><RecycleBinUUID>bin</RecycleBinUUID><EntryTemplatesGroup>tpl-group</EntryTemplatesGroup></Meta>
<Root><Group><UUID>root</UUID><Name>Root</Name>
{entry("Gmail", {"UserName": "me@example.com", "Password": "x", "URL": "https://google.com"})}
{entry("Platinum ", card, AUG_2029)}
{entry("Phone line", {"Number": "5551234567", "URL": ""})}
<Group><UUID>tpl-group</UUID><Name>Templates</Name>{entry("Credit card", {"Number": "", "CVV": ""})}</Group>
<Group><UUID>bin</UUID><Name>Recycle Bin</Name>{entry("Old Visa", {"Number": "4111111111111111", "CVV": "1"})}</Group>
<Group><UUID>shop</UUID><Name>Shopping</Name>
{entry("Store card", {"Number": "4111 1111 1111 1111", "CVC": "123", "URL": "https://shop.example.com"}, AUG_2029_EAST)}
</Group></Group></Root></KeePassFile>"""

rows = [("Root", "Gmail", "me@example.com", "https://google.com"), ("Root", "Platinum ", "", ""),
        ("Root", "Phone line", "", ""), ("Root/Shopping", "Store card", "", "https://shop.example.com")]
buf = io.StringIO()
w = csv.writer(buf)
w.writerow(["Group", "Title", "Username", "Password", "URL", "Notes", "TOTP", "Icon", "Last Modified", "Created"])
for g, t, u, url in rows:
    w.writerow([g, t, u, "x", url, "", "", "0", "2026-11-26T00:00:00Z", "2026-11-26T00:00:00Z"])
CSV = buf.getvalue()


def fake_cli(*args):
    if args[:3] == ("export", "-f", "csv"):
        return CSV
    if args[:3] == ("export", "-f", "xml"):
        return XML
    if args[:1] == ("show",):
        return "login-password\n"
    raise AssertionError(f"unexpected keepassxc-cli call {args}")


b = kp.KeePassLoginBackend({"database": "/nowhere.kdbx"})
b._cli = fake_cli
b.is_unlocked = lambda: True
items = b.list_items()
cards = [m for m in items if m.kind == "payment"]
by_label = {m.label: m for m in cards}
plat = next((m for m in cards if m.label.startswith("Platinum")), None)

brand = getattr(kp, "card_brand", None)
check("brands from the number: Amex, Visa, Mastercard, Discover",
      brand is not None and [brand(n) for n in ("378282246310005", "4111111111111111", "5555555555554444",
                                                "6011111111111117")] == ["Amex", "Visa", "Mastercard", "Discover"])
check("the phone's Platinum card is listed as a card (Dec 9)", plat is not None)
check("its label says the brand and the last 4 only", plat is not None and plat.label == "Platinum (Amex ending 0005)"
      and "378282" not in plat.label and "1234" not in plat.label)
check("a card without a URL is listed but bound to no site (Hermes fills cards only on their own site)",
      plat is not None and plat.origin is None)
check("a card isn't also listed as a login", not any(m.kind == "login" and m.label.strip() == "Platinum" for m in items))
check("logins still list as before", any(m.kind == "login" and m.label == "Gmail" and m.origin == "https://google.com"
                                         for m in items))
check("an entry whose Number isn't a card number isn't a card", "Phone line" not in str(list(by_label)))
check("the phone's card template and the recycle bin are left out", len(cards) == 2)
store_card = by_label.get("Store card (Visa ending 1111)")
check("a card saved with a URL is bound to that site", store_card is not None
      and store_card.origin == "https://shop.example.com" and store_card.id == "kp:Shopping/Store card")
secret = b.resolve_secret(plat.id) if plat is not None else {}
check("filling reads the number, code, name and expiry from KeePass",
      secret == {"card_number": "378282246310005", "cvc": "1234", "cardholder_name": "TEST PERSON",
                 "exp_month": "08", "exp_year": "2029"})
secret2 = b.resolve_secret(store_card.id) if store_card is not None else {}
check("the expiry month holds in any time zone (the 1st at midnight east of London)",
      secret2.get("exp_month") == "08" and secret2.get("exp_year") == "2029" and secret2.get("cvc") == "123")
gmail = next((m for m in items if m.label == "Gmail"), None)
check("a login's secret is still only its password", gmail is not None
      and b.resolve_secret(gmail.id) == {"password": "login-password"})
print("keepass cards ok" if not fails else f"keepass cards FAILED: {fails}")
sys.exit(1 if fails else 0)
