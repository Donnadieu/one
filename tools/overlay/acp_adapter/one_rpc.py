"""One: One's app calls its own engine plugins' RPC methods through its ACP connection.

Added by One (copied into the engine's acp_adapter/ by Installer.applyRPC, hooked at the end of gateway_server.py).
Hermes 0.23 serves a plugin's RPC methods (``ctx.register_rpc``) on the session gateway as
``plugin.<plugin_id>.<name>``, but One talks to the engine only over ACP, which has no way to reach them. This adds
ACP's own extension request ``_one/rpc`` {"method": "plugin.one-…", "params": {…}} to Hermes's ACP agent and passes it
to the gateway connection the agent already holds. Only One's own plugins (``plugin.one-``) are reachable; params are
never logged (a master password rides in one).
"""
from __future__ import annotations

import logging

logger = logging.getLogger("acp_adapter.one_rpc")

PREFIX = "plugin.one-"


def install(cls):
    """Patch ``GatewayACPAgent`` (idempotent)."""
    if getattr(cls, "_one_rpc", False):
        return
    orig = getattr(cls, "ext_method", None)

    async def ext_method(self, method, params):
        if method != "one/rpc":
            if orig is not None:
                return await orig(self, method, params)
            import acp
            raise acp.RequestError.method_not_found(f"_{method}")
        target = str((params or {}).get("method") or "")
        if not target.startswith(PREFIX):
            return {"ok": False, "error": "only One's own engine plugins can be called this way"}
        args = (params or {}).get("params") or {}
        try:
            gateway = await self._client()
            result = await gateway.rpc(target, **(args if isinstance(args, dict) else {}))
            return result if isinstance(result, dict) else {"ok": True, "result": result}
        except Exception as e:  # the kind only: the error text could echo what was sent
            logger.info("one rpc: %s failed (%s)", target, type(e).__name__)
            return {"ok": False, "error": f"the engine couldn't do that ({type(e).__name__})"}

    cls.ext_method = ext_method
    cls._one_rpc = True
