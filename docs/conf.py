"""Sphinx settings. Build with: sphinx-build -W --keep-going docs build-site"""
import re
from pathlib import Path

root = Path(__file__).parent.parent
project = "rawfuse"
author = "Aleksandr Motsjonov"
copyright = "Aleksandr Motsjonov. Apache License 2.0"
version = release = re.search(r"project\(\w+ VERSION ([\d.]+)", (root / "CMakeLists.txt").read_text()).group(1)

extensions = ["myst_parser", "sphinx_design", "sphinx_copybutton"]
exclude_patterns = ["README.md", "PIPELINE_DESIGN.md", "REVIEW.md"]  # The last two are private notes, ignored by git
myst_enable_extensions = ["attrs_block", "attrs_inline", "colon_fence", "deflist"]
myst_heading_anchors = 4

html_theme = "furo"
html_title = f"rawfuse {release}"
html_static_path = ["static"]
html_css_files = ["style.css"]
html_theme_options = {
    "source_repository": "https://github.com/soswow/rawtoaces-hdr-fuser/",
    "source_branch": "main",
    "source_directory": "docs/",
    "footer_icons": [],
}
copybutton_exclude = ".linenos, .gp, .go"


def outside_links(app, docname, source):
    """ALGORITHM.md and ALIGNMENT.md also link to files outside docs/, which GitHub shows."""
    source[0] = source[0].replace("](../", "](https://github.com/soswow/rawtoaces-hdr-fuser/blob/main/") if docname.isupper() else source[0]


def setup(app):
    app.connect("source-read", outside_links)
