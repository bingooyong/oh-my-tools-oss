#!/usr/bin/env python3
"""Validate the imported documents and planning artifacts without running the App."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
from urllib.parse import unquote
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[2]
PARENT = ROOT / '.trellis/tasks/11-14-oh-my-tools-v2-plan'
DOCS = ROOT / 'docs/oh-my-tools-v2'


def read_json(path):
    return json.loads(path.read_text())


def acyclic(ids, edges):
    remaining = set(ids)
    while remaining:
        ready = {item for item in remaining if not any(b == item and a in remaining for a, b in edges)}
        if not ready:
            return False
        remaining -= ready
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-zip', type=Path, help='Optional original download to compare byte-for-byte')
    parser.add_argument('--output', type=Path, help='Write a JSON validation report')
    args = parser.parse_args()
    checks = []

    def check(name, condition, detail=None):
        checks.append({'name': name, 'status': 'PASS' if condition else 'FAIL', 'detail': detail})

    archive = ROOT / 'docs/Oh-My-Tools-V2.0-Complete-Documentation.zip'
    payload = archive.read_bytes()
    digest = hashlib.sha256(payload).hexdigest()
    imported = read_json(PARENT / 'research/import-verification.json')
    check('archive_sha256', digest == imported['zip_sha256'], digest)
    if args.source_zip:
        check('download_copy_bytes', args.source_zip.read_bytes() == payload)
    with ZipFile(archive) as zipped:
        check('archive_crc', zipped.testzip() is None)
        entries = [entry for entry in zipped.infolist() if not entry.is_dir()]
        safe = all(not PurePosixPath(entry.filename).is_absolute()
                   and '..' not in PurePosixPath(entry.filename).parts for entry in entries)
        check('archive_paths', safe)
        matching = safe and all((ROOT / 'docs' / entry.filename).is_file()
                               and (ROOT / 'docs' / entry.filename).read_bytes() == zipped.read(entry)
                               for entry in entries)
        check('extracted_bytes', matching and len(entries) == 38, len(entries))
    source_root = ROOT / 'docs/Oh-My-Tools-V2.0-Documentation'
    manifest = re.findall(r'`([^`]+)`\s*---\s*`([a-f0-9]{64})`',
                          (source_root / 'MANIFEST-SHA256.md').read_text())
    check('manifest_hashes', len(manifest) == 37 and all(
        hashlib.sha256((source_root / name).read_bytes()).hexdigest() == expected
        for name, expected in manifest), len(manifest))

    dag = read_json(PARENT / 'task-dag.json')
    nodes = dag['nodes']
    ids = {node['id'] for node in nodes}
    edges = {(dependency, node['id']) for node in nodes for dependency in node['depends_on']}
    source_text = (ROOT / dag['source']).read_text()
    source_edges = set(re.findall(r'(WP\d+)(?:\[[^\]]*\])?\s*-->\s*(WP\d+)', source_text))
    additions = {(edge['from'], edge['to']) for edge in dag['additional_edges']}
    check('module_nodes', ids == {'WP' + str(i) for i in range(15)} and len(nodes) == 15)
    check('module_edges', len(source_edges) == 28 and len(additions) == 5
          and edges == source_edges | additions and len(edges) == 33, len(edges))
    check('module_dag_acyclic', all(a in ids and b in ids for a, b in edges) and acyclic(ids, edges))
    parent_record = read_json(PARENT / 'task.json')
    children = {Path(node['task_path']).name for node in nodes}
    check('parent_children', set(parent_record['children']) == children)

    context_count = 0
    markdown_files = list(DOCS.glob('*.md'))
    for directory in [PARENT] + [ROOT / node['task_path'] for node in nodes]:
        record = read_json(directory / 'task.json')
        check('task:' + directory.name, record['status'] == 'planning'
              and record.get('package') == 'mac-devpilot'
              and (directory == PARENT or record['parent'] == PARENT.name))
        files = [directory / name for name in ['prd.md', 'design.md', 'implement.md']]
        check('artifacts:' + directory.name, all(path.is_file() and path.stat().st_size for path in files))
        markdown_files += list(directory.rglob('*.md'))
        for name in ['implement.jsonl', 'check.jsonl']:
            rows = [json.loads(line) for line in (directory / name).read_text().splitlines() if line.strip()]
            context_count += len(rows)
            check('context:' + directory.name + '/' + name,
                  bool(rows) and all(row.get('reason') and row.get('file')
                  and not Path(row['file']).is_absolute() and (ROOT / row['file']).is_file() for row in rows))

    trace = read_json(PARENT / 'traceability.json')['items']
    expected_ids = ({'G-%03d' % i for i in range(1, 11)} | {'RTM-%03d' % i for i in range(1, 13)}
                    | {'Q-%03d' % i for i in range(1, 17)} | {'E2E-%02d' % i for i in range(1, 9)})
    check('traceability_ids', {item['id'] for item in trace} == expected_ids and len(trace) == 46)
    check('traceability_planned', all(item['status'] == 'PLANNED' and item['evidence'] is None
          and item['planned_test_id'] and set(item['work_packages']) <= ids for item in trace)
          and len({item['planned_test_id'] for item in trace}) == 46)
    matrix_rows = re.findall(r'^\| ([\w-]+) \| [^|]+ \| ([^|]+) \| ([^|]+) \| ([^|]+) \|$',
                             (PARENT / 'traceability.md').read_text(), re.M)
    matrix = {key: (set(re.findall(r'WP\d+', work)), test.strip(), state.strip())
              for key, work, test, state in matrix_rows if key in expected_ids}
    check('traceability_markdown', len(matrix) == 46 and all(
        matrix.get(item['id']) == (set(item['work_packages']), item['planned_test_id'], item['status'])
        for item in trace))
    q16 = next(item for item in trace if item['id'] == 'Q-016')
    check('resource_owners', set(q16['work_packages']) == ids and all('Q-016' in node['q'] for node in nodes))

    gates = dag['milestone_gates']
    expected_owners = ['WP2', 'WP5', 'WP8', 'WP10', 'WP13']
    gate_ids = {gate['id'] for gate in gates}
    gate_edges = {(gate['previous_gate'], gate['id']) for gate in gates if gate['previous_gate']}
    valid_gates = len(gates) == 5 and len(gate_ids) == 5
    for index, gate in enumerate(gates):
        valid_gates = valid_gates and gate['owner'] == expected_owners[index]
        valid_gates = valid_gates and gate['previous_gate'] == (gates[index - 1]['id'] if index else None)
        end = [2, 5, 8, 10, 12][index]
        valid_gates = valid_gates and set(gate['requires_work_packages']) == {'WP' + str(i) for i in range(end + 1)}
        valid_gates = valid_gates and gate['status'] == 'PLANNED' and gate['evidence'] is None
        if index < 4:
            owner = next(node for node in nodes if node['id'] == gate['owner'])
            valid_gates = valid_gates and all(gate['id'] in (ROOT / owner['task_path'] / file).read_text()
                                            for file in ['prd.md', 'implement.md'])
    check('milestone_gates', valid_gates and acyclic(gate_ids, gate_edges), len(gates))

    broken = []
    absolute = []
    for path in set(markdown_files):
        for destination in re.findall(r'\]\(([^)]+)\)', path.read_text()):
            destination = destination.strip().strip('<>')
            if re.match(r'^[a-zA-Z][a-zA-Z0-9+.-]*:', destination) or destination.startswith('#'):
                continue
            destination = unquote(destination.split('#')[0])
            destination = re.sub(r':\d+$', '', destination)
            target = Path(destination)
            if target.is_absolute():
                absolute.append(str(path.relative_to(ROOT)) + ': ' + destination)
            elif not (path.parent / target).exists():
                broken.append(str(path.relative_to(ROOT)) + ': ' + destination)
    check('relative_markdown_links', not absolute, absolute)
    check('markdown_links_exist', not broken, broken)
    diff = subprocess.run(['git', 'diff', '--check'], cwd=ROOT, capture_output=True, text=True)
    check('git_diff_check', diff.returncode == 0, (diff.stdout + diff.stderr).strip())
    report = {'date_utc': datetime.now(timezone.utc).isoformat(), 'scope': 'documentation and planning only',
              'status': 'PASS' if all(item['status'] == 'PASS' for item in checks) else 'FAIL',
              'archive_sha256': digest, 'task_count': len(nodes) + 1, 'context_entries': context_count,
              'module_edges': len(edges), 'milestone_gates': len(gates), 'traceability_ids': len(trace),
              'product_tests': 'NOT_RUN; no product changes', 'checks': checks}
    if args.output:
        args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps({key: value for key, value in report.items() if key != 'checks'}, ensure_ascii=False))
    for item in checks:
        if item['status'] == 'FAIL':
            print(json.dumps(item, ensure_ascii=False))
    return 0 if report['status'] == 'PASS' else 1


if __name__ == '__main__':
    sys.exit(main())
