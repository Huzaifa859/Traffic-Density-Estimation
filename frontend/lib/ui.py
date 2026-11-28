"""Streamlit-specific helpers shared by the pages."""
from __future__ import annotations

import streamlit as st

from .process import ProcessManager

LABEL_COLORS = {"LOW": "#2e7d32", "MEDIUM": "#f9a825", "HIGH": "#c62828"}


@st.cache_resource
def get_manager() -> ProcessManager:
    """One ProcessManager per Streamlit server, kept across reruns (SPEC 7.2)."""
    return ProcessManager()


def leftover_banner(pm: ProcessManager) -> bool:
    """Offer to keep or stop processes left running by an earlier server (SPEC 7.2).

    Returns True while such processes are waiting for a decision (callers
    should not start new ones meanwhile).
    """
    if not pm.leftovers:
        return False
    with st.container(border=True):
        st.warning("Processes started by an earlier session of this app are still running: "
                   + "; ".join(pm.leftover_summary()) + ".", icon=":material/warning:")
        k1, k2, _ = st.columns([1.3, 1.3, 4])
        k1.button("Keep watching", type="primary", on_click=pm.adopt_leftovers, width="stretch",
                  help="Show and control them here as if this session had started them.")
        k2.button("Stop them", on_click=pm.stop_leftovers, width="stretch",
                  help="Stop the backend cleanly, then the grabber; force them if they do not exit.")
    return True


def exit_text(code: int | None) -> str:
    """Readable process exit code. Windows reports a killed process as
    4294967295 (-1 read as unsigned)."""
    if code is None:
        return "unknown"
    if code >= 2 ** 31:
        code -= 2 ** 32
    return f"{code}, it was killed or crashed" if code < 0 else str(code)


def label_badge(label: str) -> None:
    """Large colored traffic label (LOW green, MEDIUM amber, HIGH red)."""
    color = LABEL_COLORS.get(label, "#757575")
    text = label or "—"
    text_color = "#212121" if label == "MEDIUM" else "#ffffff"
    st.markdown(
        f"<div style='background:{color};color:{text_color};border-radius:12px;"
        f"padding:18px 0;text-align:center;font-size:2.6rem;font-weight:700;"
        f"letter-spacing:0.08em'>{text}</div>",
        unsafe_allow_html=True,
    )
