"""Streamlit entry point: streamlit run frontend/app.py (or run.bat)."""
import streamlit as st

st.set_page_config(page_title="Traffic Density Estimation", page_icon=":material/traffic:", layout="wide")

pages = [
    st.Page("pages/1_Setup.py", title="Setup", icon=":material/tune:"),
    st.Page("pages/2_Live_Monitor.py", title="Live Monitor", icon=":material/monitoring:", default=True),
    st.Page("pages/3_Analysis.py", title="Analysis", icon=":material/insights:"),
    st.Page("pages/4_Evaluation.py", title="Evaluation", icon=":material/fact_check:"),
]
st.navigation(pages).run()
