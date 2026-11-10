"""Run pytest and export safe outcome metadata, without raw failure dumps or credentials."""
import json
from pathlib import Path
import sys
import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT))


class Report:
    def __init__(self):
        self.results = []
    def pytest_runtest_logreport(self, report):
        if report.when == 'call' or (report.when == 'setup' and report.outcome != 'passed'):
            self.results.append({'test':report.nodeid,'phase':report.when,'outcome':report.outcome,
                                 'duration_seconds':round(report.duration,4)})


if __name__=='__main__':
    plugin=Report()
    code=pytest.main([str(ROOT/'tests'),'-q','-p','no:cacheprovider'],plugins=[plugin])
    output=ROOT/'results/phase2/c-acceptance/logs/01-all-regression-results.json'
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps({'exit_code':int(code),'passed':sum(r['outcome']=='passed' for r in plugin.results),
                                 'results':plugin.results},ensure_ascii=False,indent=2),encoding='utf-8')
    raise SystemExit(code)
