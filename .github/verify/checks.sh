#!/usr/bin/env bash
# Throwaway measurements, run inside the devcontainer. Reports, does not judge.
set -uo pipefail
echo "RESULT arch=$(uname -m) user=$(id -un)"
echo "RESULT chrome=$(google-chrome --version 2>&1 | head -1)"
echo "RESULT chrome_size=$(du -sh /opt/google/chrome 2>/dev/null | cut -f1)"
echo "RESULT apt_sources=$(ls /etc/apt/sources.list.d/ | tr '\n' ' ')"
grep -rhi google /etc/apt/sources.list.d/ 2>/dev/null | sed 's/^/RESULT google_source: /'
sudo apt-get update > /tmp/apt.log 2>&1; echo "RESULT apt_update_exit=$?"
grep -E '^(E|W):' /tmp/apt.log | head -5
ls .git/hooks | grep -v sample | tr '\n' ' ' | sed 's/^/RESULT hooks: /'; echo
if command -v google-chrome > /dev/null; then
  timeout 60 google-chrome --headless=new --dump-dom about:blank > /tmp/c.log 2>&1; echo "RESULT chrome_start_exit=$?"
  grep -iE 'sandbox|FATAL' /tmp/c.log | head -3
fi
poetry run playwright install --with-deps chromium > /tmp/pw.log 2>&1; echo "RESULT chromium_exit=$?"
poetry run python -c "from selenium.webdriver.common.selenium_manager import SeleniumManager as S; print('RESULT driver', S().binary_paths(['--browser','chrome']))" 2>&1 | tail -1
poetry run pytest -m white_box -q -p no:cacheprovider --no-cov > /tmp/white.log 2>&1; echo "RESULT white_box_exit=$?"
poetry run pre-commit run --all-files > /tmp/hooks.log 2>&1; echo "RESULT hooks_exit=$? passed=$(grep -c 'Passed$' /tmp/hooks.log)"
poetry run pip install -q --only-binary=:all: robotframework==7.5.1 pytest-xdist==3.8.0
poetry run pytest -c pytest.toml --no-cov -q -n auto --dist worksteal -p no:cacheprovider -rfE --junitxml=junit.xml > pytest.log 2>&1
echo "RESULT pytest_exit=$?"
poetry run pytest -c pytest.toml --no-cov -q -n auto --dist worksteal -p no:cacheprovider -rfE --junitxml=junit2.xml > pytest2.log 2>&1
echo "RESULT pytest_second_run_exit=$?"
poetry run python - <<'PY'
import collections, re
import xml.etree.ElementTree as ET
bad, why = collections.Counter(), collections.Counter()
for case in ET.parse("junit.xml").iter("testcase"):
    for tag in ("failure", "error"):
        for node in case.findall(tag):
            bad[case.get("classname")] += 1
            text = (node.get("message") or "") + (node.text or "")
            hit = re.search(r"No usable sandbox|cannot find Chrome binary|Chromium distribution 'chrome' is not found|session not created|Chrome instance exited|DevToolsActivePort|unable to obtain driver", text, re.I)
            why[hit.group(0) if hit else "other: " + (node.get("message") or "")[:110].replace("\n", " ")] += 1
print("RESULT total_bad", sum(bad.values()))
for f in ("junit.xml", "junit2.xml"):
    n = collections.Counter()
    for s in ET.parse(f).iter("testsuite"):
        for k in ("tests", "failures", "errors", "skipped"): n[k] += int(s.get(k, 0))
    print("RESULT suite", f, dict(n))
for case in ET.parse("junit2.xml").iter("testcase"):
    if case.find("failure") is not None or case.find("error") is not None: print("RESULT second_run_bad", case.get("classname"), case.get("name")[:90])
for k, v in bad.most_common(): print("RESULT file", v, k)
for k, v in why.most_common(15): print("RESULT why", v, k)
PY
