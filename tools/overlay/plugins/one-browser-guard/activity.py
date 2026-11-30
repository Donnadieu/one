"""What a helper or bot did outside its own notes (stub: the check comes first)."""

from typing import Any


def after(**_: Any) -> None:
    return None


def hook(tabs_after: Any, log: Any, **tools: Any) -> Any:
    """The plugin's post_tool_call: the tab notes, then this. Noting what it did never breaks a tool call."""
    def run(**kw: Any) -> None:
        tabs_after(**kw)
        try:
            after(**tools, **kw)
        except Exception as e:
            if log:
                log(f"activity notes error: {e}")
        return None
    return run
