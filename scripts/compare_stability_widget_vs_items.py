#!/usr/bin/env python3
"""
Compare Test stability (flakiness) widget leaf metrics vs recomputation from /item API.

Uses OAuth token file or RP_TOKEN env; same filterId / launchesLimit / isLatest as requested.

Usage:
  export RP_TOKEN=$(curl -s -u ui:uiman ... # see scripts/test-stability-widget-api.sh)
  python3 scripts/compare_stability_widget_vs_items.py

Requires: Python 3.9+, urllib (stdlib).

Env: ``ITEM_HTTP_TIMEOUT`` (default 900s) — slow ``/item`` queries can exceed 600s on large projects.
"""

from __future__ import annotations

import json
import os
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from datetime import datetime
from typing import Any, Dict, List, Optional, Tuple

BASE = os.environ.get("RP_BASE", "http://localhost:3000")
PROJECT = os.environ.get("PROJECT", "default_personal")
API = f"{BASE}/api/v1/{PROJECT}"
FILTER_ID = int(os.environ.get("FILTER_ID", "952"))
LAUNCHES_LIMIT = int(os.environ.get("LAUNCHES_LIMIT", "1000"))
WIDGET_ID = int(os.environ.get("WIDGET_ID", "1582"))
MODULE_VALUE = os.environ.get("MODULE_ATTR_VALUE", "voice")
EXEC_WINDOW = int(os.environ.get("EXEC_WINDOW", "10"))
MAX_TESTS = int(os.environ.get("MAX_TESTS", "40"))
ITEM_HTTP_TIMEOUT = int(os.environ.get("ITEM_HTTP_TIMEOUT", "900"))


def http_json(method: str, url: str, token: str, params: Optional[Dict[str, Any]] = None) -> Any:
    if params:
        q = urllib.parse.urlencode(params, doseq=True)
        sep = "&" if "?" in url else "?"
        url = url + sep + q
    req = urllib.request.Request(
        url,
        headers={"Authorization": f"Bearer {token}", "accept": "application/json"},
        method=method,
    )
    ctx = ssl.create_default_context()
    with urllib.request.urlopen(req, timeout=ITEM_HTTP_TIMEOUT, context=ctx) as resp:
        return json.loads(resp.read().decode())


def oauth_token() -> str:
    tok = os.environ.get("RP_TOKEN")
    if tok:
        return tok.strip()
    import subprocess

    r = subprocess.run(
        [
            "curl",
            "-sS",
            "-u",
            "ui:uiman",
            "-X",
            "POST",
            f"{BASE}/uat/sso/oauth/token",
            "-H",
            "Content-Type: application/x-www-form-urlencoded",
            "--data-urlencode",
            "grant_type=password",
            "--data-urlencode",
            "username=superadmin",
            "--data-urlencode",
            "password=RpLocal2025!",
            "--data-urlencode",
            "scope=ui",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if r.returncode != 0:
        sys.stderr.write(r.stderr)
        raise RuntimeError("oauth curl failed")
    data = json.loads(r.stdout)
    t = data.get("access_token")
    if not t:
        raise RuntimeError(f"No access_token: {data}")
    return t


def fetch_widget_leaf(token: str, submodule: str) -> Dict[str, Any]:
    params = [
        ("attributes", MODULE_VALUE),
        ("attributes", submodule),
    ]
    url = f"{API}/widget/multilevel/{WIDGET_ID}"
    return http_json("GET", url, token, params)


def fetch_all_items(token: str, test_name: str) -> List[Dict[str, Any]]:
    """Paginate /item until all rows read.

    Note: a curl probe with ``page=0/1/2`` returned the same ``content`` when ``totalPages``
    was 1; if pagination params differ in your RP version, verify when ``totalElements`` > page size.
    """
    all_rows: List[Dict[str, Any]] = []
    page_idx = 0
    while True:
        params = {
            "filterId": FILTER_ID,
            "isLatest": "true",
            "launchesLimit": str(LAUNCHES_LIMIT),
            "filter.eq.name": test_name,
            "page": str(page_idx),
        }
        url = f"{API}/item"
        data = http_json("GET", url, token, params)
        content = data.get("content") or []
        page_meta = data.get("page") or {}
        all_rows.extend(content)
        total_pages = int(page_meta.get("totalPages") or 1)
        if page_idx + 1 >= total_pages or not content:
            break
        page_idx += 1
        if page_idx > 500:
            raise RuntimeError("Too many pages — abort")
    return all_rows


def logical_launch_key(it: Dict[str, Any]) -> str:
    pn = it.get("pathNames") or {}
    lp = pn.get("launchPathName") or {}
    name = lp.get("name")
    if isinstance(name, str) and name.strip():
        return name.strip()
    lid = it.get("launchId")
    return f"launchId:{lid}"


def parse_time(s: Optional[str]) -> datetime:
    if not s:
        return datetime.min.replace(tzinfo=None)
    # e.g. 2025-12-08T01:43:51.802Z
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    return datetime.fromisoformat(s)


def normalize_status(s: Optional[str]) -> str:
    return (s or "").upper()


def recompute_metrics(items: List[Dict[str, Any]], exec_window: int) -> Tuple[int, int, int, int]:
    """
    Mirrors commons-dao classifier: per logical launch keep last exec_window rows by start time,
    merge timelines, sort globally, count transitions; launchCount = distinct logical keys on ALL
    rows passed in (full scope list).
    Returns (launch_count, execution_count_m, transitions, flakiness_percent)
    """
    if not items:
        return 0, 0, 0, 0

    launch_count = len({logical_launch_key(it) for it in items})

    # Group by logical launch
    by_launch: Dict[str, List[Dict[str, Any]]] = defaultdict(list)
    for it in items:
        by_launch[logical_launch_key(it)].append(it)

    window_rows: List[Dict[str, Any]] = []
    for _, rows in by_launch.items():
        rows_sorted = sorted(rows, key=lambda r: (parse_time(r.get("startTime")), int(r.get("id") or 0)))
        start_idx = max(0, len(rows_sorted) - exec_window)
        window_rows.extend(rows_sorted[start_idx:])

    window_rows.sort(
        key=lambda r: (parse_time(r.get("startTime")), int(r.get("id") or 0))
    )
    m = len(window_rows)
    if m < 2:
        return launch_count, m, 0, 0

    trans = 0
    for i in range(m - 1):
        a = normalize_status(window_rows[i].get("status"))
        b = normalize_status(window_rows[i + 1].get("status"))
        if a != b:
            trans += 1
    pairs = m - 1
    fpct = int(round(100.0 * trans / pairs)) if pairs > 0 else 0
    return launch_count, m, trans, fpct


def compare_submodule(token: str, submodule: str, max_tests: Optional[int] = None) -> None:
    if max_tests is None:
        max_tests = MAX_TESTS
    print(f"\n{'=' * 80}\nSubmodule: {submodule}\n{'=' * 80}", flush=True)
    print(
        f"(Fetching widget multilevel/{WIDGET_ID} attributes={MODULE_VALUE},{submodule} — may take minutes…)",
        flush=True,
    )
    wjson = fetch_widget_leaf(token, submodule)
    if wjson.get("errorCode"):
        print("Widget error:", wjson)
        return
    cp = wjson.get("contentParameters") or {}
    exec_window = int(cp.get("itemsCount") or EXEC_WINDOW)
    print(f"Widget itemsCount (exec window): {exec_window}")

    result = (wjson.get("content") or {}).get("result") or {}
    tests = result.get("testStabilityFlakiness") or []
    print(f"Leaf tests in widget: {len(tests)} (comparing first {max_tests})", flush=True)
    mismatches = []

    for i, t in enumerate(tests[:max_tests], 1):
        name = t.get("name") or ""
        print(f"  [{i}/{max_tests}] /item + recompute: {name[:65]}…", flush=True)
        w_lc = int(t.get("launchCount") or 0)
        w_ex = int(t.get("executionCount") or 0)
        w_tr = int(t.get("transitions") or 0)
        w_fp = int(t.get("flakinessPercent") or 0)

        try:
            items = fetch_all_items(token, name)
        except urllib.error.HTTPError as e:
            print(json.dumps({"name": name[:80], "error": f"HTTP {e.code}"}), flush=True)
            mismatches.append({"name": name[:70], "error": f"HTTP {e.code}"})
            continue
        except (TimeoutError, urllib.error.URLError, OSError, ConnectionError) as e:
            # ConnectionError covers http.client.RemoteDisconnected ("Remote end closed connection")
            print(json.dumps({"name": name[:80], "error": str(e)}), flush=True)
            mismatches.append({"name": name[:70], "error": str(e)})
            continue

        lc, m, tr, fp = recompute_metrics(items, exec_window)

        ok = (
            lc == w_lc
            and m == w_ex
            and tr == w_tr
            and fp == w_fp
        )
        row = {
            "name": name[:80],
            "items_rows": len(items),
            "widget": {"launchCount": w_lc, "executionCount": w_ex, "transitions": w_tr, "fp": w_fp},
            "item_api": {"launchCount": lc, "executionCount": m, "transitions": tr, "fp": fp},
            "match": ok,
        }
        if not ok:
            mismatches.append(row)
        print(json.dumps(row, ensure_ascii=False))

    print(f"\n--- Summary {submodule}: mismatches {len(mismatches)} / compared {min(len(tests), max_tests)} ---")
    if mismatches:
        print("NOTE: If launchesLimit (%s) < launches in scope, or item list differs from widget SQL, counts may diverge." % LAUNCHES_LIMIT)


def main() -> None:
    token = oauth_token()
    compare_submodule(token, "outbound-callcontrols")
    compare_submodule(token, "inbound-callcontrols")


if __name__ == "__main__":
    main()
