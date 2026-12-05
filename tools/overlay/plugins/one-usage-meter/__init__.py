"""One: the Claude plan's usage meter reads percent, as a Hermes plugin (Hermes audit fix 9).

One used to append a hook to Hermes's own ``agent/account_usage.py`` and copy its module next to it, so every Hermes
update had to repair the file. Now Hermes loads this plugin (``plugins.enabled``) and ``register`` wraps the meter's
reader in memory: Hermes's files stay as Hermes wrote them, and ``hermes plugins disable one-usage-meter`` turns it off.
The fix itself is ``meter.py`` (unchanged from the hook's module). It never raises: a meter it can't wrap stays as is.
"""

from __future__ import annotations

import importlib.util
import logging
from pathlib import Path

logger = logging.getLogger(__name__)


def _meter():
    spec = importlib.util.spec_from_file_location("one_usage_meter_fix", Path(__file__).with_name("meter.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def install() -> bool:
    """Wraps Hermes's meter reader (agent.account_usage). True when it is wrapped."""
    try:
        import agent.account_usage as usage

        return bool(_meter().install(usage))
    except Exception as e:  # never break Hermes
        logger.warning("one-usage-meter not installed: %s", e)
        return False


def register(ctx) -> None:
    install()
