"""The localization package is plain Python: import it without the integration
(and so without Home Assistant)."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "custom_components" / "immersive_home"))
