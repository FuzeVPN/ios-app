#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Verify the public qualification registry without SDKs or private evidence."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path, PurePosixPath
import re

VERDICTS = {'validated', 'failed', 'blocked', 'not_applicable'}
LABELS = {'validated': 'Validé', 'failed': 'Échec reproduit', 'blocked': 'Bloqué', 'not_applicable': 'Non applicable'}
COUNT_LABELS = {'validated': 'validés', 'failed': 'échecs reproduits', 'blocked': 'bloqués', 'not_applicable': 'non applicable'}
# Evidence must bind every artifact it cites by SHA-256 and, unless its kind is a
# static inspection, report non-empty test counts. Entries registered for 0.2.10+74016
# before that rule are exempt by name: evidence by ID and file SHA-256 (a changed file
# loses its exemption), artifacts by ID and version.
STATIC_EVIDENCE_KINDS = {'binary_static_verification', 'source_and_artifact_hashes', 'clean_reconstruction_comparison',
                         'pinned_upstream_byte_comparison', 'cryptographic_and_hash_verification',
                         'component_license_inspection', 'documentation_and_source_boundaries',
                         'installed_prerequisite_metadata'}
LEGACY_EVIDENCE = {
    'E74016CHECKS': '72080e98f478f2e93f3a3a967d0a322aa9a4025305c204c8e01b6e24289dc37f',
    'E74016TRACE': '270a6d29e3fce500205aaec48f821bd93d03bac07f26e509d982c81c4a50aa2f',
    'EREBUILD': 'be71f84c12e839193aabdfc3ed2de948e5c307f613f18cb7b39b694de1fa479c',
    'EFONTS': 'aecda5eade15f356bb733ab457e97b9512007292880c6acc2c003f0de0bcd813',
    'EJDK': '38d70c88efcec61023d29cb47a5ec4cb24e7d1ce151ff7952a2866c4547110d3',
    'EPROVENANCE': '03fcc28b97bf2643ea9e77ff189783350b22671e9837e225676f90cf3a46dbe0',
    'E74008PLAY': 'e5ab4844da0cbc68ff97228dafd0fbd52a5df4e32c96f49cb7caa8637246d69f',
    'EAPI035': 'c7500c1390c2fd36e3adbfda0392ed21ea4b0ec73b60a7d71a6ce29f782fe684',
    'EAPI043': 'fc3abfd61f05c02a05c56d241bff359e09fc55ba7b6874f312240066375b3158',
    'EGOOGLE': '0300b090d8f7a6865ddf25f655daab2111196719f6283a345c03256c5ec0166b',
    'E74002NETWORK': 'd55783892d88e4304ad90d1dfb594da90ccd8abc37e6b917a21b12cb4344db83',
    'EVMINSTRUMENT': 'f919402cdfe8b9094a1cdf39d0f2dc9f2f3c020151d3f7c1a93dae01d261a6ca',
    'EVM16K': '0097dc8d7cdbac093b674fd69aaf06737211626ce76db9458e22277d4502ad65',
    'ESIGILL35': 'eacbff28c8d85024282f4edcbda11e6728631db55ec35af66ac50274cea44d92',
    'ELICENSES': '6fa0050766d2edaf0720ac9b2d1ac19301b05f83f798566afd7a5026fccfcb03',
    'EPERIMETER': '494c7263b6158e06eb44d85a4d3f1fc5e791192b722912e4a4c9a5c16d31371e',
}
LEGACY_ARTIFACTS = {
    'source-74016': '0.2.10+74016', 'fixture-74016': '74016 isolated instrumentation',
    'api-035': 'schema035 observation 2026-10-04', 'api-037': 'schema037 historical OAuth deployment',
    'api-043': 'schema043 observation 2026-10-11', 'client-74002': '74002 historical x86_64 probes',
    'toolchain': 'Flutter3.44.7/Temurin17.0.20.1+1/NDK28.2',
}

def read(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))

def safe_file(root, name):
    relative = PurePosixPath(name)
    if relative.is_absolute() or '..' in relative.parts or '\\' in name or ':' in name:
        raise ValueError(f'Unsafe repository path: {name}')
    path = root.joinpath(*relative.parts)
    if not path.is_file() or path.is_symlink() or not path.resolve().is_relative_to(root.resolve()):
        raise ValueError(f'Missing or unsafe file: {name}')
    return path

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def validate(root, registry):
    errors = []
    def require(condition, message):
        if not condition:
            errors.append(message)
    require(registry.get('schema') == 1, 'Unsupported registry schema')
    artifacts = registry.get('artifacts', {})
    require('apk-74016' in artifacts, 'Missing reference APK')
    for key, artifact in artifacts.items():
        require(bool(artifact.get('version')), f'{key}: missing version')
        if 'sha256' in artifact or LEGACY_ARTIFACTS.get(key) != artifact.get('version'):
            require(bool(re.fullmatch('[0-9a-f]{64}', str(artifact.get('sha256')))), f'{key}: missing or invalid artifact hash')
    evidence = {}
    supporting_evidence = set()
    for entry in registry.get('evidence', []):
        key = entry.get('id')
        require(key not in evidence, f'Duplicate evidence: {key}')
        try:
            path = safe_file(root, entry['path'])
            digest = sha(path)
            require(digest == entry.get('sha256'), f'{key}: evidence hash mismatch')
            payload = read(path)
            require(payload.get('id') == key, f'{key}: evidence ID mismatch')
            require(payload.get('artifacts') == entry.get('artifacts'), f'{key}: evidence artifact mismatch')
            require(payload.get('kind') == entry.get('kind'), f'{key}: evidence kind mismatch')
            for artifact_id in entry.get('artifacts', []):
                require(artifact_id in artifacts, f'{key}: unknown artifact {artifact_id}')
            bound = payload.get('artifact_sha256', {})
            counts = payload.get('test_counts')
            historical = LEGACY_EVIDENCE.get(key) == digest
            static = entry.get('kind') in STATIC_EVIDENCE_KINDS
            if not historical:
                require(isinstance(bound, dict) and set(bound) == set(entry.get('artifacts', [])) and bool(bound)
                        and all(re.fullmatch('[0-9a-f]{64}', str(value)) for value in bound.values()),
                        f'{key}: evidence must bind each cited artifact by SHA-256')
                require(static or (isinstance(counts, dict) and counts.get('total')),
                        f'{key}: test evidence without executed test counts')
            for artifact_id, artifact_digest in (bound.items() if isinstance(bound, dict) else []):
                require(artifact_digest == artifacts.get(artifact_id, {}).get('sha256'), f'{key}: wrong APK or artifact hash')
            if historical or static:
                supporting_evidence.add(key)
            if counts is not None:
                fields = ['total', 'passed', 'failures', 'errors', 'skipped']
                valid = isinstance(counts, dict) and all(type(counts.get(f)) is int and counts[f] >= 0 for f in fields)
                require(valid, f'{key}: invalid test counts')
                if valid:
                    require(counts['total'] == sum(counts[f] for f in fields[1:]), f'{key}: ignored/failed tests counted as passed')
                    if not historical and not static:
                        require(counts['total'] > counts['skipped'], f'{key}: no test was executed')
                        exclusions = payload.get('skipped_tests', {})
                        require(isinstance(exclusions, dict) and len(exclusions) == counts['skipped']
                                and all(name.strip() and isinstance(reason, str) and reason.strip()
                                        for name, reason in exclusions.items()),
                                f'{key}: each skipped test needs a name and a reason')
                    if counts['passed']:
                        supporting_evidence.add(key)
            text = path.read_text(encoding='utf-8')
            mac_prefix = '/' + 'Users' + '/'
            linux_prefix = '/' + 'home' + '/'
            host_path_pattern = r'(?i)[a-z]:[\\/]+(?:users|windows)|' + re.escape(mac_prefix) + '|' + re.escape(linux_prefix) + r'[^/]+/'
            require(not re.search(host_path_pattern, text), f'{key}: private host path')
            require(not re.search(r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.', text), f'{key}: private key or token')
            evidence[key] = entry
        except (ValueError, KeyError, OSError, json.JSONDecodeError) as error:
            errors.append(f'{key}: {error}')
    items = {}
    for item in registry.get('items', []):
        key = item.get('id')
        require(bool(re.fullmatch(r'Q\d{3}', str(key))), f'Invalid item ID: {key}')
        require(key not in items, f'Duplicate item: {key}')
        items[key] = item
        require(item.get('verdict') in VERDICTS, f'{key}: invalid verdict')
        for field in ['claim', 'date', 'environment', 'method', 'result', 'scope']:
            require(bool(item.get(field)), f'{key}: missing {field}')
        refs = item.get('evidence', [])
        require(bool(refs), f'{key}: verdict without evidence')
        for ref in refs:
            require(ref in evidence, f'{key}: missing evidence {ref}')
        if item.get('verdict') == 'validated':
            require(any(ref in supporting_evidence for ref in refs), f'{key}: no supporting inspection or passed test')
        for artifact_id in item.get('artifacts', []):
            require(artifact_id in artifacts, f'{key}: unknown artifact {artifact_id}')
            if item.get('verdict') == 'validated':
                require(any(ref in supporting_evidence and artifact_id in evidence.get(ref, {}).get('artifacts', [])
                            for ref in refs), f'{key}: evidence linked to wrong APK/version or no passed test')
        if item.get('verdict') in ['blocked', 'failed']:
            require(bool(item.get('prerequisites')), f'{key}: missing next prerequisite')
        for doc in item.get('documents', []):
            try:
                safe_file(root, doc)
            except ValueError as error:
                errors.append(f'{key}: {error}')
    inventory = registry.get('inventory', [])
    require(bool(inventory), 'Empty reservation inventory')
    seen = set()
    for occurrence in inventory:
        key = (occurrence.get('path'), occurrence.get('line'))
        require(key not in seen, f'Duplicate reservation {key}')
        seen.add(key)
        require(bool(occurrence.get('original_text')), f'{key}: missing original wording')
        refs = occurrence.get('items', [])
        require(bool(refs) or bool(occurrence.get('excluded_reason')), f'{key}: reservation without verdict')
        for ref in refs:
            require(ref in items, f'{key}: unknown qualification {ref}')
            if ref in items:
                require(occurrence['path'] in items[ref].get('documents', []), f'{key}: missing document coverage in {ref}')
    sbom = read(root/'docs/SBOM.spdx.json')
    licenses = read(root/'docs/validation-evidence/licenses.json')['packages']
    indexed = {p['id']: p for p in licenses}
    require(len(indexed) == len(licenses), 'Duplicate license audit item')
    require(set(indexed) == {p['SPDXID'] for p in sbom['packages']}, 'Incomplete SBOM audit coverage')
    for package in sbom['packages']:
        item = indexed.get(package['SPDXID'], {})
        for field in ['licenseDeclared', 'licenseConcluded']:
            require(package.get(field) == item.get(field), f"{package['SPDXID']}: {field} diverges from audit")
        for field, value in package.items():
            if value == 'NOASSERTION':
                require(bool(item.get('remaining_unknown_fields', {}).get(field)), f"{package['SPDXID']}: unexplained NOASSERTION {field}")
        require(bool(item.get('reason')), f"{package['SPDXID']}: missing license verdict reason")
    for license_info in sbom.get('hasExtractedLicensingInfos', []):
        if license_info.get('extractedText') == 'NOASSERTION':
            require(bool(license_info.get('comment')) and bool(license_info.get('seeAlsos')), f"{license_info['licenseId']}: unexplained custom license text")
    covered={(u['id'],u['field']) for u in registry.get('original_sbom_unknown_fields', [])}
    for id,field in covered:
        require(id in indexed, f'{id}: original unknown is not audited')
        if id in indexed:
            require(bool(indexed[id].get('reason')), f'{id}: unknown field {field} has no audit reason')
    return errors

def render(registry):
    counts = Counter(i['verdict'] for i in registry['items'])
    lines = ['# Qualification documentée — 0.2.10+74016', '',
             'État daté du 14 octobre 2026. Chaque résultat s’applique uniquement aux versions, environnements et méthodes indiqués. Les preuves publiques sont des extraits expurgés ; leurs originaux restent conservés hors du dépôt.', '',
             f"Bilan : **{len(registry['items'])} points** — " + ', '.join(f"{counts[v]} {COUNT_LABELS[v]}" for v in ['validated','failed','blocked','not_applicable']) + '.', '',
             'Référence APK ARM32/ARM64 : `'+registry['artifacts']['apk-74016']['sha256']+'`.', '',
             'Sources 74016 conservées par le commit `'+registry['source_snapshot_commit']+'`, après la base publique `'+registry['base_commit']+'`. Les mises à jour documentaires et outils d’audit ultérieurs ne constituent pas une nouvelle livraison Android.', '',
             '[Registre machine](validation.json) · [Audit des 106 composants SPDX](validation-evidence/licenses.json)', '',
             '| Point | Verdict | Résultat et périmètre |', '| --- | --- | --- |']
    for item in registry['items']:
        lines.append(f"| [{item['id']}](#{item['id'].lower()}) — {item['claim'].replace('|','/')} | {LABELS[item['verdict']]} | {item['result'].replace('|','/')} |")
    for item in registry['items']:
        lines += ['', f"<a id=\"{item['id'].lower()}\"></a>", f"## {item['id']} — {item['claim']}", '',
                  '**'+LABELS[item['verdict']]+'** — '+item['result'], '',
                  '**Périmètre :** '+item['scope'], '', '**Environnement :** '+item['environment'], '',
                  '**Méthode :** '+item['method'], '', '**Date :** '+item['date'], '',
                  '**Preuves :** '+', '.join(f"[{ref}]({next(e['path'] for e in registry['evidence'] if e['id']==ref).removeprefix('docs/')})" for ref in item['evidence'])+'.']
        if item.get('prerequisites'):
            lines += ['', '**Pour compléter :** '+item['prerequisites']]
    lines += ['', '## Vérification', '', '```powershell', 'python tools/check_validation.py', "python -m unittest discover -s tools/tests -p 'test_check_validation.py'", '```', '',
              'Le contrôle vérifie les liens locaux, les empreintes publiques, les versions associées, les comptes de tests, les verdicts, chaque occurrence inventoriée et chaque champ NOASSERTION du SBOM. Il ne réexécute pas les parcours historiques ni les services distants.', '',
              f'Une preuve doit lier par SHA-256 chaque artefact qu’elle cite et, sauf inspection statique, fournir des comptes de tests non vides. Les {len(LEGACY_EVIDENCE)} preuves et {len(LEGACY_ARTIFACTS)} artefacts enregistrés pour 74016 avant cette règle en sont exemptés nommément dans `tools/check_validation.py` : chaque preuve par son empreinte, chaque artefact par sa version.', '']
    return '\n'.join(lines)

def check_markdown_links(root):
    errors = []
    documents = [*root.glob('*.md'), *root.glob('docs/*.md'), root/'android/native-provenance/README.md', root/'android/source-distribution/README.md', root/'assets/fonts/GoogleSans-TRADEMARKS.md']
    for document in documents:
        if not document.is_file():
            continue
        text = document.read_text(encoding='utf-8-sig')
        for match in re.finditer(r'\[[^\]]*\]\((?:<([^>]+)>|([^\s)]+))\)', text):
            target = match.group(1) or match.group(2)
            if re.match(r'[a-zA-Z][a-zA-Z0-9+.-]*:', target) or target.startswith('#'):
                continue
            path = (document.parent/target.split('#', 1)[0]).resolve()
            if not path.exists() or not path.is_relative_to(root.resolve()):
                errors.append(f'{document.relative_to(root)}: broken local link {target}')
    return errors

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--render', action='store_true', help='Regenerate the human-readable report')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    registry = read(root/'docs/validation.json')
    errors = validate(root, registry)
    expected = render(registry)
    report = root/'docs/VALIDATION.md'
    if args.render and not errors:
        report.write_text(expected, encoding='utf-8')
    elif not report.is_file() or report.read_text(encoding='utf-8') != expected:
        errors.append('Human-readable report diverges; run --render after updating the registry')
    errors.extend(check_markdown_links(root))
    if errors:
        print('\n'.join('FAIL: '+error for error in errors))
        return 1
    print(f"PASS: {len(registry['items'])} qualification items, {len(registry['inventory'])} reservation occurrences, {len(registry['evidence'])} evidence files, complete SPDX coverage")
    return 0

if __name__ == '__main__':
    raise SystemExit(main())
