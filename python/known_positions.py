"""The real tag and animal positions the validation checks against.

They are not in this repository: no real animal or tag data goes in it
(Michael, 2026-12-18). They are read from a private JSON file:

    $UAVRT_TAG_POSITIONS, if set; otherwise
    <uavrt hub>/PRIVATE/known_tag_positions.json, when this repository sits
        in the uavrt hub (PRIVATE is ignored by the hub's git); otherwise
    $UAVRT_FLIGHT_DATA/known_tag_positions.json.

Each entry is [latitude, longitude]. Keys: cumbria_launch,
cumbria_tag40_site, cumbria_tag42_site, ponui_kiwi_case1, ponui_kiwi_case2.

Without the file, load() returns None and the checks that need a known
position say so and skip; nothing else changes.
"""

import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))


def path():
    env = os.environ.get("UAVRT_TAG_POSITIONS")
    if env:
        return env
    hub = os.path.join(os.path.dirname(os.path.dirname(HERE)), "PRIVATE",
                       "known_tag_positions.json")
    if os.path.exists(hub):
        return hub
    data = os.environ.get("UAVRT_FLIGHT_DATA") or os.path.expanduser(
        "~/Library/CloudStorage/OneDrive-NorthernArizonaUniversity/"
        "FLIGHT_TESTING_DATA")
    return os.path.join(data, "known_tag_positions.json")


def load():
    """{key: (lat, lon)}, or None when the private file is not here."""
    p = path()
    if not os.path.exists(p):
        return None
    with open(p) as fh:
        raw = json.load(fh)
    return {k: tuple(v) for k, v in raw.items() if not k.startswith("_")}


MISSING = ("The known tag positions are not on this machine (%s). They are "
           "private and kept out of the repository; see known_positions.py.")
