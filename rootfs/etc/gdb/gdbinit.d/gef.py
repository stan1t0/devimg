# devimg: load gef system-wide unless GEF_DISABLE is set to a non-empty value.
import os

if not os.environ.get("GEF_DISABLE") and os.path.exists("/opt/gef/gef.py"):
    gdb.execute("source /opt/gef/gef.py")
