#!/usr/bin/env python3
"""
generate_iso27002_id_upsert.py

Generates an ID-keyed UPSERT script (and its rollback) for the GRAC Practice &
Obligation catalogue from the ISO/IEC 27002 master workbook
(GRAC_ISO27002_Complete_Practice_Obligation_Master_<ver>.xlsx).

Sheets read : Practices, State, Execution, Assurance, Event Response,
              Constraint, Obligation Index, Controls
Keys        : requirement_id         (Practices)
              obligation_id          (Obligation Index, by Obligation No)
              obligation_evidence_id (each obligation sheet)

  id present  -> the record is UPDATED, only the fields whose value differs
  id missing  -> a new Practice / Obligation / Evidence spec is INSERTED

Usage
-----
  python generate_iso27002_id_upsert.py <workbook.xlsx> \
         [--migration 084] [--version 1.9] [--out-dir ..]

  Writes  <out-dir>/<migration>_iso_27002_v<ver>_id_upsert.sql
          <out-dir>/<migration>_iso_27002_v<ver>_id_upsert_rollback.sql
          <out-dir>/<migration>_iso_27002_v<ver>_id_upsert_generator_report.txt

Requires openpyxl.  Run the SQL with
  sqlcmd -S <server> -d <database> -f 65001 -i <migration>_iso_27002_v<ver>_id_upsert.sql
"""
import argparse
import datetime
import os
import sys
from collections import OrderedDict, defaultdict

import openpyxl

# =====================================================================
# 1. WORKBOOK -> STAGING
# =====================================================================
TYPE_SHEETS = OrderedDict([
    ('State', 'State'),
    ('Execution', 'Execution'),
    ('Assurance', 'Assurance'),
    ('Event Response', 'EventResponse'),
    ('Constraint', 'Constraint'),
])
HEADER_ROW = 4  # 1-based row holding the column names on every data sheet
STD_FREQ = {'Annual', 'Quarterly', 'Monthly', 'Half-Yearly', 'Weekly', 'Daily', 'Continuous', 'One-Time'}
# Frequency rule of 066/081: event wording -> Event Driven, other free text -> Custom.
EVENT_PREFIX = ('on ', 'for each', 'for every', 'before ', 'upon ', 'when ', 'after ', 'at each', 'at every', 'per ')
CADENCE = {'one-time evidence': 'OneTime', 'recurring evidence': 'Recurring'}

# Columns that belong to the evidence row (everything else on an obligation
# sheet is an obligation field and repeats on each evidence row).
EVIDENCE_COLS = {
    'Sl No', 'Evidence Type', 'Cadence', 'Retention Period', 'Evidence Description', 'Results', 'Validation Status',
    'Remarks', 'obligation_evidence_id', 'evidence_obligation_id', 'Evidence Mapping Status', 'GRAC Evidence Status',
    'Mapping Notes', 'obligation_id', 'requirement_id', 'obligation_name', 'Obligation Mapping Status',
    'GRAC Obligation Status',
}


def clean(v):
    """Cell -> trimmed text, or None for blank / 'None' / 'NULL' / 'N/A'."""
    if v is None:
        return None
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    s = str(v).replace('\r\n', '\n').strip()
    if s == '' or s.upper() in ('NONE', 'NULL', 'N/A'):
        return None
    return s


def as_int(v):
    s = clean(v)
    if s is None:
        return None
    try:
        return int(float(s))
    except ValueError:
        return None


def read_sheet(wb, name):
    rows = list(wb[name].iter_rows(values_only=True))
    hdr = [clean(h) for h in rows[HEADER_ROW - 1]]
    out = []
    for i, r in enumerate(rows[HEADER_ROW:], start=HEADER_ROW + 1):
        if not any(c not in (None, '') for c in r):
            continue
        d = dict(zip(hdr, r))
        d['_row'] = i
        out.append(d)
    return hdr, out


def map_frequency(text):
    t = clean(text)
    if t is None:
        return None, None
    if t in STD_FREQ:
        return t, 'standard'
    if t.lower().startswith(EVENT_PREFIX):
        return 'Event Driven', 'rule: event wording'
    return 'Custom', 'rule: compound wording'


def build(path):
    wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
    notes = defaultdict(list)          # section -> lines for the generator report

    # ---------------- Controls: framework_statement_id <-> control reference
    ctrl = {}
    if 'Controls' in wb.sheetnames:
        rows = list(wb['Controls'].iter_rows(values_only=True))
        h = list(rows[0])
        for r in rows[1:]:
            d = dict(zip(h, r))
            if d.get('framework_statement_id') and clean(d.get('statement_reference')):
                ctrl[clean(d['statement_reference'])] = int(d['framework_statement_id'])

    # ---------------- Practices
    _, prow = read_sheet(wb, 'Practices')
    ref_ids = {clean(p.get('GRAC requirement_name (reference)')): as_int(p.get('GRAC requirement_id (reference)'))
               for p in prow if clean(p.get('GRAC requirement_name (reference)'))}
    practices = []
    for seq, p in enumerate(prow, start=1):
        name = clean(p['Practice Name'])
        rid = as_int(p.get('requirement_id')) or ref_ids.get(name)
        controls = [c.strip() for c in (clean(p.get('Controls Answered')) or '').split(',') if c.strip()]
        practices.append(OrderedDict(
            seq=seq, requirement_id=rid, sheet_code=clean(p['Practice Code']), practice_name=name,
            practice_statement=clean(p['Description']), objective=clean(p['Objective']),
            keywords=clean(p['Keywords']), home_statement_id=as_int(p.get('framework_statement_id')),
            source_reference=clean(p.get('Source Reference (ISO/IEC 27002:2022)')),
            controls=controls, row=p['_row']))
    pr_by_name = {p['practice_name']: p for p in practices}
    if len(pr_by_name) != len(practices):
        sys.exit('Duplicate Practice Name on the Practices sheet.')
    for p in practices:
        if not p['requirement_id']:
            notes['New Practices (no requirement_id) -- will be INSERTED'].append(
                f"{p['sheet_code']}  {p['practice_name']}  (row {p['row']})")
            missing = [c for c in p['controls'] if c not in ctrl]
            if missing:
                sys.exit(f"New Practice {p['sheet_code']}: Controls Answered {missing} not on the Controls sheet.")

    # ---------------- Obligation Index: Obligation No -> GRAC ids
    _, irow = read_sheet(wb, 'Obligation Index')
    index = {clean(r['Obligation No']): dict(obligation_id=as_int(r.get('obligation_id')),
                                              index_name=clean(r.get('Obligation Name'))) for r in irow}

    # ---------------- Obligation sheets
    obligations, evidence = [], []
    oseq = 0
    for sheet, tcode in TYPE_SHEETS.items():
        _, rows = read_sheet(wb, sheet)
        groups = OrderedDict()
        for r in rows:
            groups.setdefault(clean(r['Obligation No']), []).append(r)
        for no, grp in groups.items():
            f = grp[0]

            def g(k, _f=f):
                return clean(_f.get(k))

            ix = index.get(no, {})
            oid = ix.get('obligation_id')
            ev_oids = {as_int(x.get('evidence_obligation_id')) for x in grp if as_int(x.get('evidence_obligation_id'))}
            if oid and ev_oids and ev_oids != {oid}:
                sys.exit(f'{sheet} {no}: Obligation Index id {oid} disagrees with evidence_obligation_id {ev_oids}.')
            if not oid and ev_oids:
                if len(ev_oids) > 1:
                    sys.exit(f'{sheet} {no}: evidence rows point at several obligations {ev_oids}.')
                oid = next(iter(ev_oids))
            pname = g('Practice Name')
            prac = pr_by_name.get(pname)
            if prac is None:
                sys.exit(f'{sheet} {no}: Practice "{pname}" is not on the Practices sheet.')
            oseq += 1
            o = OrderedDict(
                seq=oseq, obligation_id=oid, sheet_obligation_no=no, type_code=tcode, practice_seq=prac['seq'],
                obligation_name=g('Obligation Name'),
                obligation_desc=g('Obligation Description') if tcode == 'State' else g('Description'),
                keywords=g('Keywords'),
                attribute=None, operator=None, state_value=None, unit=None, tolerance=None,
                action=None, exec_freq_text=None, exec_freq_option=None, trigger_condition=None,
                responsible_party=None, due_within=None,
                verification_method=None, assurance_scope=None, assurance_party=None,
                trigger_mode=None, event_domain=None, event_name=None, sla_days=None,
                assur_freq_text=None, assur_freq_option=None,
                trigger_event=None, response_action=None, sla_value=None, sla_unit=None, escalation_path=None,
                prohibited_condition=None, constraint_scope=None, exception_policy=None,
                detail_extra=None, validation_status=g('Validation Status'), retention=None)
            extra = []
            if tcode == 'State':
                o.update(attribute=g('Attribute'), operator=g('Operator'), state_value=g('Value'), unit=g('Unit'),
                         tolerance=g('Tolerance'))
                if g('Tolerance Basis'):
                    extra.append('Tolerance basis: ' + g('Tolerance Basis'))
            elif tcode == 'Execution':
                opt, how = map_frequency(f.get('Execution Frequency'))
                o.update(action=g('Action'), exec_freq_text=g('Execution Frequency'), exec_freq_option=opt,
                         trigger_condition=g('Trigger Condition (not in Execution field spec — review only)'),
                         responsible_party=g('Responsible Party'),
                         due_within=g('Due Within (not in Execution field spec — review only)'))
                if how and how.startswith('rule'):
                    notes['Frequency wording reduced by rule (check)'].append(f'{no}: "{o["exec_freq_text"]}" -> {opt}')
            elif tcode == 'Assurance':
                mode = (g('Trigger Mode') or '').replace(' ', '')
                if mode not in ('Scheduled', 'EventDriven'):
                    sys.exit(f'{sheet} {no}: unknown Trigger Mode "{g("Trigger Mode")}".')
                o.update(verification_method=g('Verification Method'), assurance_scope=g('Scope'),
                         assurance_party=g('Assurance Party'), trigger_mode=mode)
                if mode == 'EventDriven':
                    o.update(event_domain=g('Event Domain'), event_name=g('Event'),
                             sla_days=as_int(f.get('Due Within (days)')))
                else:
                    opt, how = map_frequency(f.get('Assurance Frequency'))
                    o.update(assur_freq_text=g('Assurance Frequency'), assur_freq_option=opt)
                    if how and how.startswith('rule'):
                        notes['Frequency wording reduced by rule (check)'].append(f'{no}: "{o["assur_freq_text"]}" -> {opt}')
            elif tcode == 'EventResponse':
                o.update(trigger_event=g('Trigger Event'), response_action=g('Response Action'),
                         sla_value=as_int(f.get('SLA Value')), sla_unit=g('SLA Unit'), escalation_path=g('Escalation Path'))
                if g('SLA Start Point'):
                    extra.append('SLA start point: ' + g('SLA Start Point'))
                if g('SLA Calculation Basis'):
                    extra.append('SLA calculation basis: ' + g('SLA Calculation Basis'))
            else:
                o.update(prohibited_condition=g('Prohibited Condition'), constraint_scope=g('Scope'),
                         exception_policy=g('Exception Policy'))
            if tcode in ('Execution', 'Assurance'):
                for label, col in (('Initial implementation evidence (setup)', 'Initial Implementation Evidence (Setup)'),
                                   ('Ongoing / scheduled activity evidence', 'Ongoing / Scheduled Activity Evidence'),
                                   ('Failure & exception handling evidence', 'Failure & Exception Handling Evidence')):
                    if g(col):
                        extra.append(label + ':\n' + g(col))
            o['detail_extra'] = '\n'.join(extra) if extra else None

            # Obligation fields repeat on every evidence row. Where they differ
            # the FIRST row is used: in ver1.9 every such case is an edit made
            # on the first row only, the later rows still carrying ver1.8 text.
            ob_cols = [c for c in f.keys() if c and c not in EVIDENCE_COLS and not str(c).startswith('_')]
            differing = sorted({c for x in grp[1:] for c in ob_cols if clean(x.get(c)) != clean(f.get(c))})
            if differing:
                notes['Obligation fields differing between repeated rows -- first row used'].append(
                    f'{sheet} {no} (rows {", ".join(str(x["_row"]) for x in grp)}): {", ".join(differing)}')
            if not oid:
                notes['New Obligations (no obligation_id) -- will be INSERTED'].append(
                    f'{sheet} {no}  {o["obligation_name"]}  (row {f["_row"]})')
            elif ix.get('index_name') != o['obligation_name']:
                notes['Obligation renamed in the sheet (matched by Obligation No)'].append(
                    f'{no} id {oid}: "{ix.get("index_name")}" -> "{o["obligation_name"]}"')
            obligations.append(o)

            for x in grp:
                note = clean(x.get('Mapping Notes'))
                e = OrderedDict(
                    obligation_evidence_id=as_int(x.get('obligation_evidence_id')), obl_seq=oseq,
                    sheet_obligation_no=no, evidence_type_name=clean(x.get('Evidence Type')),
                    evidence_cadence=CADENCE.get((clean(x.get('Cadence')) or '').lower()),
                    retention_period=clean(x.get('Retention Period')),
                    evidence_details=clean(x.get('Evidence Description')),
                    sl_no=clean(x.get('Sl No')), flagged_old=1 if note and 'out of import' in note.lower() else 0,
                    sheet=sheet, sheet_row=x['_row'])
                if e['evidence_type_name'] is None or e['evidence_cadence'] is None:
                    sys.exit(f'{sheet} row {x["_row"]}: Evidence Type or Cadence missing/unknown.')
                evidence.append(e)

    # ---------------- id / name uniqueness inside the workbook
    for key, rows in (('requirement_id', practices), ('obligation_id', obligations),
                      ('obligation_evidence_id', evidence)):
        seen = defaultdict(int)
        for r in rows:
            if r[key]:
                seen[r[key]] += 1
        d = [k for k, v in seen.items() if v > 1]
        if d:
            sys.exit(f'Duplicate {key} in the workbook: {d[:10]}')
    names = defaultdict(list)
    for o in obligations:
        names[o['obligation_name']].append(o['sheet_obligation_no'])
    d = {k: v for k, v in names.items() if len(v) > 1}
    if d:
        sys.exit(f'Duplicate Obligation Name in the workbook: {list(d.items())[:5]}')

    # ---------------- id-less evidence rows of one obligation + type: merged (one spec per type, as 081)
    merged, buckets = [], OrderedDict()
    for e in evidence:
        if e['obligation_evidence_id']:
            merged.append(e)
        else:
            buckets.setdefault((e['obl_seq'], e['evidence_type_name'].lower()), []).append(e)
    for grp in buckets.values():
        e = OrderedDict(grp[0])
        if len(grp) > 1:
            e['evidence_details'] = '\n'.join(x['evidence_details'] for x in grp if x['evidence_details'])
            e['evidence_cadence'] = 'Recurring' if any(x['evidence_cadence'] == 'Recurring' for x in grp) else 'OneTime'
            e['sl_no'] = ', '.join(x['sl_no'] or '' for x in grp)
            e['flagged_old'] = 1 if all(x['flagged_old'] for x in grp) else 0
            notes['New evidence rows merged (same obligation + type)'].append(
                f'{e["sheet_obligation_no"]} {e["evidence_type_name"]}: rows {", ".join(str(x["sheet_row"]) for x in grp)}')
        merged.append(e)
        notes['Evidence rows without obligation_evidence_id (insert candidates)'].append(
            f'{e["sheet"]} row {e["sheet_row"]} {e["sheet_obligation_no"]} {e["evidence_type_name"]}'
            + ('  [workbook: keep out of import until reviewed]' if e['flagged_old'] else ''))
    for i, e in enumerate(merged, start=1):
        e['seq'] = i

    # requirement_obligation.retention_requirement = first evidence retention (as 081),
    # rows the workbook keeps out of import are only used when nothing else has one.
    for o in obligations:
        mine = [e for e in evidence if e['obl_seq'] == o['seq'] and e['retention_period']]
        mine.sort(key=lambda e: e['flagged_old'])
        o['retention'] = mine[0]['retention_period'] if mine else None

    # NOT NULL columns of the target tables (026 / 001)
    required = {'State': ['attribute', 'operator', 'state_value'], 'Execution': ['action'],
                'Assurance': ['verification_method'], 'EventResponse': ['trigger_event', 'response_action'],
                'Constraint': ['prohibited_condition']}
    bad = [f"{o['sheet_obligation_no']}.{c}" for o in obligations for c in required[o['type_code']] + ['obligation_name']
           if not o[c]]
    bad += [f"{p['sheet_code']}.Practice Name/Description" for p in practices
            if not p['practice_name'] or not p['practice_statement']]
    if bad:
        sys.exit('Mandatory value(s) blank in the workbook: ' + ', '.join(bad[:30]))

    prac_ctrl = [(p['seq'], c, ctrl[c]) for p in practices if not p['requirement_id'] for c in p['controls']]
    return dict(practices=practices, obligations=obligations, evidence=merged, prac_ctrl=prac_ctrl, notes=notes)


# =====================================================================
# 2. SQL HELPERS
# =====================================================================
def q(v):
    if v is None:
        return 'NULL'
    if isinstance(v, bool):
        return '1' if v else '0'
    if isinstance(v, int):
        return str(v)
    return "N'" + str(v).replace("'", "''") + "'"


def values_insert(table, cols, rows, chunk=200):
    if not rows:
        return f'-- (no rows for {table})\n'
    out = []
    for i in range(0, len(rows), chunk):
        part = rows[i:i + chunk]
        out.append(f'INSERT {table}\n  ({",".join(cols)}) VALUES\n'
                   + ',\n'.join('  (' + ','.join(q(r[c]) for c in cols) + ')' for r in part) + ';\n')
    return '\n'.join(out)


# ---------------------------------------------------------------------
# Field specs: one entry per target table. Each field is
#   (column, label, new value expression, old display expr, new display expr)
# display exprs are only needed where the column holds an id.
# ---------------------------------------------------------------------
NB = "N'␀'"   # null sentinel for comparisons


def specs():
    S = []
    S.append(dict(
        tbl='requirement', key='requirement_id', entity='requirements', eid='x.requirement_id',
        ref="CONCAT(x.requirement_code, N' - ', x.requirement_name)",
        frm="GRAC_New.requirement x JOIN #prac p ON p.requirement_id = x.requirement_id AND p.is_new = 0",
        fields=[
            ('requirement_name', 'Practice Name', 'p.practice_name', None, None),
            ('requirement_statement', 'Practice Description', 'p.practice_statement', None, None),
            ('objective', 'Objective', 'p.objective', None, None),
            ('keywords', 'Keywords', 'p.keywords', None, None),
        ]))
    S.append(dict(
        tbl='requirement_obligation', key='obligation_id', entity='obligations', eid='x.obligation_id',
        ref='x.obligation_name',
        frm=("GRAC_New.requirement_obligation x JOIN #obl o ON o.obligation_id = x.obligation_id AND o.is_new = 0\n"
             "     LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.exec_freq_used"),
        fields=[
            ('obligation_name', 'Obligation Name', 'o.obligation_name', None, None),
            ('obligation_text', 'Obligation Description', 'o.obligation_desc', None, None),
            ('keywords', 'Keywords', 'o.keywords', None, None),
            ('requirement_id', 'Practice', 'o.requirement_id',
             '(SELECT r.requirement_name FROM GRAC_New.requirement r WHERE r.requirement_id = x.requirement_id)',
             '(SELECT r.requirement_name FROM GRAC_New.requirement r WHERE r.requirement_id = o.requirement_id)'),
            ('execution_frequency_id', 'Execution Frequency', 'fx.reference_option_id',
             '(SELECT v.option_value FROM GRAC_New.reference_option v WHERE v.reference_option_id = x.execution_frequency_id)',
             'fx.option_value'),
            ('retention_requirement', 'Retention Requirement', 'o.retention', None, None),
        ]))
    det = "JOIN #obl o ON o.obligation_id = x.obligation_id AND o.is_new = 0 AND o.type_code = N'{t}' JOIN @detail d ON d.seq = o.seq"
    rem = ("CONCAT(CASE WHEN x.remarks LIKE N'Bulk load % (ISO/IEC 27002:2022 master ver%).%' "
           "THEN LEFT(x.remarks, CHARINDEX(N').', x.remarks) + 1) ELSE d.prov END, d.body)")
    S.append(dict(
        tbl='obligation_state_rule', key='state_rule_id', entity='obligations', eid='x.obligation_id', ref='o.obligation_name',
        frm="GRAC_New.obligation_state_rule x " + det.format(t='State') + " AND x.status = N'Active'",
        fields=[('attribute', 'Attribute', 'o.attribute', None, None), ('operator', 'Operator', 'o.operator', None, None),
                ('value', 'Value', 'o.state_value', None, None), ('unit', 'Unit', 'o.unit', None, None),
                ('tolerance', 'Tolerance', 'o.tolerance', None, None), ('remarks', 'State Rule Remarks', rem, None, None)]))
    S.append(dict(
        tbl='obligation_execution_spec', key='execution_spec_id', entity='obligations', eid='x.obligation_id', ref='o.obligation_name',
        frm=("GRAC_New.obligation_execution_spec x " + det.format(t='Execution') + " AND x.status = N'Active'\n"
             "     LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.exec_freq_used"),
        fields=[('action', 'Action', 'o.action', None, None),
                ('execution_frequency_id', 'Execution Frequency', 'fx.reference_option_id',
                 '(SELECT v.option_value FROM GRAC_New.reference_option v WHERE v.reference_option_id = x.execution_frequency_id)',
                 'fx.option_value'),
                ('trigger_condition', 'Trigger Condition', 'o.trigger_condition', None, None),
                ('responsible_party', 'Responsible Party', 'o.responsible_party', None, None),
                ('due_within', 'Due Within', 'o.due_within', None, None),
                ('remarks', 'Execution Remarks', rem, None, None)]))
    S.append(dict(
        tbl='obligation_assurance_spec', key='assurance_spec_id', entity='obligations', eid='x.obligation_id', ref='o.obligation_name',
        frm=("GRAC_New.obligation_assurance_spec x " + det.format(t='Assurance') + " AND x.status = N'Active'\n"
             "     LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.assur_freq_used\n"
             "     LEFT JOIN #evt ev ON ev.event_name = o.event_name AND ev.domain_name = o.event_domain"),
        fields=[('verification_method', 'Verification Method', 'd.vm', None, None),
                ('scope', 'Scope', 'o.assurance_scope', None, None),
                ('assurance_frequency_id', 'Assurance Frequency',
                 "CASE WHEN o.trigger_mode = N'EventDriven' THEN NULL ELSE fx.reference_option_id END",
                 '(SELECT v.option_value FROM GRAC_New.reference_option v WHERE v.reference_option_id = x.assurance_frequency_id)',
                 "CASE WHEN o.trigger_mode = N'EventDriven' THEN NULL ELSE fx.option_value END"),
                ('assurance_party', 'Assurance Party', 'o.assurance_party', None, None),
                ('trigger_mode', 'Trigger Mode', 'o.trigger_mode', None, None),
                ('event_type_id', 'Event', "CASE WHEN o.trigger_mode = N'EventDriven' THEN ev.event_type_id END",
                 '(SELECT CONCAT(r.event_name, N\' / \', l.event_name) FROM GRAC_New.event_type_master l '
                 'LEFT JOIN GRAC_New.event_type_master r ON r.event_type_id = l.parent_event_type_id WHERE l.event_type_id = x.event_type_id)',
                 "CASE WHEN o.trigger_mode = N'EventDriven' THEN CONCAT(o.event_domain, N' / ', o.event_name) END"),
                ('sla_days', 'Due Within (days)', "CASE WHEN o.trigger_mode = N'EventDriven' THEN o.sla_days END", None, None),
                ('remarks', 'Assurance Remarks', rem, None, None)]))
    S.append(dict(
        tbl='obligation_event_response', key='event_response_id', entity='obligations', eid='x.obligation_id', ref='o.obligation_name',
        frm="GRAC_New.obligation_event_response x " + det.format(t='EventResponse') + " AND x.status = N'Active'",
        fields=[('trigger_event', 'Trigger Event', 'o.trigger_event', None, None),
                ('response_action', 'Response Action', 'o.response_action', None, None),
                ('sla_value', 'SLA Value', 'o.sla_value', None, None), ('sla_unit', 'SLA Unit', 'o.sla_unit', None, None),
                ('escalation_path', 'Escalation Path', 'o.escalation_path', None, None),
                ('remarks', 'Event Response Remarks', rem, None, None)]))
    S.append(dict(
        tbl='obligation_constraint_rule', key='constraint_rule_id', entity='obligations', eid='x.obligation_id', ref='o.obligation_name',
        frm="GRAC_New.obligation_constraint_rule x " + det.format(t='Constraint') + " AND x.status = N'Active'",
        fields=[('prohibited_condition', 'Prohibited Condition', 'o.prohibited_condition', None, None),
                ('scope', 'Scope', 'o.constraint_scope', None, None),
                ('exception_policy', 'Exception Policy', 'o.exception_policy', None, None),
                ('remarks', 'Constraint Remarks', rem, None, None)]))
    S.append(dict(
        tbl='requirement_obligation_evidence', key='obligation_evidence_id', entity='obligations', eid='x.obligation_id',
        ref='o.obligation_name', label_prefix="CONCAT(N'Evidence ', x.obligation_evidence_id, N' - ', ",
        frm=("GRAC_New.requirement_obligation_evidence x JOIN #ev e ON e.obligation_evidence_id = x.obligation_evidence_id\n"
             "     JOIN #obl o ON o.seq = e.obl_seq\n"
             "     JOIN #evtype et ON et.evidence_type_name = e.evidence_type_name"),
        fields=[('evidence_type_id', 'Evidence Type', 'et.evidence_type_id',
                 '(SELECT t.evidence_type_name FROM GRAC_New.evidence_type_master t WHERE t.evidence_type_id = x.evidence_type_id)',
                 'e.evidence_type_name'),
                ('retention_requirement', 'Retention Period', 'e.retention_period', None, None),
                ('remarks', 'Evidence Description', 'e.evidence_details', None, None),
                ('evidence_cadence', 'Cadence', 'e.evidence_cadence', None, None)]))
    return S


def capture_sql(s):
    """SQL: record the field differences of one table into #chg."""
    vals = []
    for col, label, new, od, nd in s['fields']:
        lab = (s['label_prefix'] + f"N'{label}')") if 'label_prefix' in s else f"N'{label}'"
        vals.append(f"    (N'{col}', {lab}, CAST(x.{col} AS NVARCHAR(MAX)), CAST({new} AS NVARCHAR(MAX)), "
                    f"CAST({od or 'NULL'} AS NVARCHAR(MAX)), CAST({nd or 'NULL'} AS NVARCHAR(MAX)))")
    return f"""
-- {s['tbl']}
INSERT #chg(entity_type, entity_id, record_reference, tbl, row_id, col, label, old_raw, new_raw, old_disp, new_disp)
SELECT N'{s['entity']}', {s['eid']}, LEFT({s['ref']}, 300), N'{s['tbl']}', x.{s['key']}, f.col, LEFT(f.label, 128),
       f.o, f.n, ISNULL(f.od, f.o), ISNULL(f.nd, f.n)
FROM {s['frm']}
CROSS APPLY (VALUES
{(','+chr(10)).join(vals)}
) f(col, label, o, n, od, nd)
-- CR is ignored in the comparison (screen saves vs. bulk loads differ in line endings only)
WHERE ISNULL(REPLACE(f.o, NCHAR(13), N''), {NB}) COLLATE Latin1_General_BIN2
   <> ISNULL(REPLACE(f.n, NCHAR(13), N''), {NB}) COLLATE Latin1_General_BIN2;
"""


def apply_sql(s):
    """SQL: update the rows of one table that have an entry in #chg."""
    sets = ',\n       '.join(f'{col} = {new}' for col, _, new, _, _ in s['fields'])
    return f"""
-- {s['tbl']}
UPDATE x SET
       {sets},
       updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM {s['frm']}
WHERE EXISTS(SELECT 1 FROM #chg c WHERE c.tbl = N'{s['tbl']}' AND c.row_id = x.{s['key']});
SET @n = @@ROWCOUNT;
INSERT @upd_count(tbl, n) VALUES (N'{s['tbl']}', @n);
"""


def rollback_updates(S):
    out = []
    for s in S:
        for col, _, _, _, _ in s['fields']:
            out.append(f"""UPDATE x SET {col} = u.o, updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.{s['tbl']} x JOIN #undo_upd u ON u.t = N'{s['tbl']}' AND u.c = N'{col}' AND u.id = x.{s['key']};
SET @n_upd += @@ROWCOUNT;""")
    return '\n'.join(out)


# =====================================================================
# 3. SQL TEMPLATE
# =====================================================================
def render(data, mig, ver, src_name):
    P, O, E, PC = data['practices'], data['obligations'], data['evidence'], data['prac_ctrl']
    for p in P:
        p['is_new'] = 0 if p['requirement_id'] else 1
    for o in O:
        o['is_new'] = 0 if o['obligation_id'] else 1
    S = specs()
    tag = f'migration {mig} (ISO/IEC 27002:2022 master ver{ver})'
    n_newp = sum(p['is_new'] for p in P)
    n_newo = sum(o['is_new'] for o in O)
    n_newe = sum(1 for e in E if not e['obligation_evidence_id'])
    n_flag = sum(1 for e in E if not e['obligation_evidence_id'] and e['flagged_old'])
    n_ide = len(E) - n_newe
    ev_types = sorted({e['evidence_type_name'] for e in E}, key=str.lower)
    fname = f'{mig}_iso_27002_v{ver.replace(".", "")}_id_upsert'

    prac_cols = ['seq', 'requirement_id', 'is_new', 'sheet_code', 'practice_name', 'practice_statement', 'objective',
                 'keywords', 'home_statement_id', 'source_reference']
    obl_cols = ['seq', 'obligation_id', 'is_new', 'sheet_obligation_no', 'type_code', 'practice_seq', 'obligation_name',
                'obligation_desc', 'keywords', 'attribute', 'operator', 'state_value', 'unit', 'tolerance', 'action',
                'exec_freq_text', 'exec_freq_option', 'trigger_condition', 'responsible_party', 'due_within',
                'verification_method', 'assurance_scope', 'assurance_party', 'trigger_mode', 'event_domain',
                'event_name', 'sla_days', 'assur_freq_text', 'assur_freq_option', 'trigger_event', 'response_action',
                'sla_value', 'sla_unit', 'escalation_path', 'prohibited_condition', 'constraint_scope',
                'exception_policy', 'detail_extra', 'validation_status', 'retention']
    ev_cols = ['seq', 'obligation_evidence_id', 'obl_seq', 'evidence_type_name', 'evidence_cadence', 'retention_period',
               'evidence_details', 'sl_no', 'flagged_old', 'sheet', 'sheet_row']

    staging = (values_insert('#prac', prac_cols, P) + '\n'
               + values_insert('#prac_ctrl', ['practice_seq', 'control_reference', 'sheet_statement_id'],
                               [dict(practice_seq=a, control_reference=b, sheet_statement_id=c) for a, b, c in PC]) + '\n'
               + values_insert('#obl', obl_cols, O) + '\n'
               + values_insert('#ev', ev_cols, E) + '\n'
               + values_insert('#ev_seed', ['evidence_type_name'], [dict(evidence_type_name=t) for t in ev_types]))

    capture = ''.join(capture_sql(s) for s in S)
    apply = ''.join(apply_sql(s) for s in S)

    gen_notes = data['notes']
    note_lines = []
    for sec, lines in gen_notes.items():
        note_lines.append(f'     {sec}: {len(lines)}')

    sql = f"""/* =====================================================================
   {fname}.sql

   ID-keyed update of the Practice / Obligation / Evidence catalogue from
   {src_name}
   GENERATED by database/tools/generate_iso27002_id_upsert.py on
   {datetime.date.today().isoformat()} -- edit the workbook and regenerate rather than
   editing this file.

   WHAT IT DOES
   ------------
   The workbook carries the GRAC ids of every record it already holds:
     Practices          requirement_id                 {len(P) - n_newp} with id, {n_newp} without
     Obligations        obligation_id (Obligation Index, matched by
                        Obligation No)                 {len(O) - n_newo} with id, {n_newo} without
     Evidence specs     obligation_evidence_id         {n_ide} with id, {n_newe} without
   Sheets: Practices, State, Execution, Assurance, Event Response, Constraint.

     id present -> the record is UPDATED. Each field is compared with the
                   database (binary collation, so case and spacing count)
                   and only rows with a real difference are written. Every
                   changed field is logged with its old and new value.
     id missing -> a new record is INSERTED:
                   Practice   -> requirement (PR-### generated, as 050) +
                                 its Controls Answered statement links
                   Obligation -> requirement_obligation + typed detail +
                                 evidence + statement mapping (every
                                 statement its Practice is mapped to, as
                                 081 'practice' scope)
                   Evidence   -> requirement_obligation_evidence, see
                                 @new_evidence_policy.

   OBLIGATION IDS -- WHY BY OBLIGATION NO
   --------------------------------------
   The obligation_id cells on the five obligation sheets are XLOOKUPs on
   the Obligation NAME. ver1.9 renamed obligations (frequency words taken
   out of the name), so for those rows the cached lookup is blank although
   the obligation exists. The generator resolves the id through the
   Obligation Index by Obligation No (the stable sheet key) and checks it
   against the evidence rows' evidence_obligation_id. A renamed obligation
   is therefore UPDATED (new name), never inserted twice.

   REPEATED ROWS
   -------------
   Obligation fields repeat on each evidence row. Where the repeats differ
   the first row of the obligation is used -- in ver1.9 every such case is
   an edit made on the first row only. Listed in the generator report.

   FIELDS UPDATED
   --------------
   requirement               requirement_name, requirement_statement,
                             objective, keywords
   requirement_obligation    obligation_name, obligation_text, keywords,
                             requirement_id (Practice), execution_frequency_id,
                             retention_requirement
   typed detail (active row) every typed field + remarks (the provenance
                             sentence already there is kept; the rest --
                             frequency wording, Tolerance Basis, SLA start /
                             basis, phase evidence -- is rebuilt as 081 does)
   evidence (by its id)      evidence_type_id, retention_requirement,
                             remarks (Evidence Description), evidence_cadence
   Not touched: status of any record, Practice/Obligation <-> Statement
   mappings of existing records, requirement_obligation.remarks, and the
   workbook's review-only columns (Results, Validation Status, Remarks,
   Mapping Notes).

   CONFIGURATION (top of the batch)
   --------------------------------
   @dry_run             1 (default) = do everything, show the report, then
                        ROLL BACK. Set 0 to commit.
   @new_evidence_policy 'skip_flagged' (default) = insert id-less evidence
                        rows except those the workbook marks "Keep this old
                        row out of import until reviewed"
                        'insert_all' = insert those too
                        Either way a row is never inserted when the
                        obligation already has an ACTIVE spec of the same
                        evidence type (ux_cm_obligation_evidence_typefreq_active);
                        such rows are listed as skipped.

   SAFETY CHECKS (abort, nothing written)
   --------------------------------------
   * an id in the workbook that does not exist in this database (ids are
     IDENTITY values of the database the workbook was reconciled against)
   * an obligation whose type in the database differs from its sheet
   * an evidence id that belongs to another obligation
   * a new name that another Practice / Obligation already carries
   * an evidence type change that would give an obligation two active
     specs of one type
   * a value longer than its column (verification_method: truncated as 081)
   * a frequency / event / cadence value missing from the masters

   AUDIT AND ROLLBACK
   ------------------
   One 'Edit' audit_trace_event per changed Practice / Obligation (detail
   rows: field, old value, new value; before_json keeps the raw old values),
   one 'Add' event per inserted Practice / Obligation.
   Rollback: {fname}_rollback.sql restores the old values and retires
   what was inserted.

   GENERATOR NOTES (details in {fname}_generator_report.txt)
{chr(10).join(note_lines)}

   Run with:  sqlcmd -S <server> -d <database> -f 65001 -i {fname}.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#prac')      IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#prac_ctrl') IS NOT NULL DROP TABLE #prac_ctrl;
IF OBJECT_ID('tempdb..#obl')       IS NOT NULL DROP TABLE #obl;
IF OBJECT_ID('tempdb..#ev')        IS NOT NULL DROP TABLE #ev;
IF OBJECT_ID('tempdb..#ev_seed')   IS NOT NULL DROP TABLE #ev_seed;
IF OBJECT_ID('tempdb..#evtype')    IS NOT NULL DROP TABLE #evtype;
IF OBJECT_ID('tempdb..#evt')       IS NOT NULL DROP TABLE #evt;
IF OBJECT_ID('tempdb..#chg')       IS NOT NULL DROP TABLE #chg;
IF OBJECT_ID('tempdb..#ins')       IS NOT NULL DROP TABLE #ins;
IF OBJECT_ID('tempdb..#skip')      IS NOT NULL DROP TABLE #skip;
IF OBJECT_ID('tempdb..#pair')      IS NOT NULL DROP TABLE #pair;
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
DECLARE @by                          NVARCHAR(100) = N'build@grac.in';
DECLARE @dry_run                     BIT           = 1;               -- 1 = report and ROLL BACK; 0 = commit
DECLARE @new_evidence_policy         NVARCHAR(20)  = N'skip_flagged'; -- 'skip_flagged' | 'insert_all'
DECLARE @seed_evidence               BIT           = 1;               -- create missing evidence types
DECLARE @one_time_frequency_fallback NVARCHAR(100) = N'Custom';       -- when no 'One-Time' frequency option exists
DECLARE @long_text_policy            NVARCHAR(20)  = N'truncate';     -- 'truncate' | 'abort' (verification_method)
DECLARE @target_release_id           BIGINT        = NULL;            -- only for NEW obligations, when their Practices span several releases

DECLARE @tag NVARCHAR(200) = N'{tag}';
DECLARE @type_state BIGINT, @type_exec BIGINT, @type_assur BIGINT, @type_event BIGINT, @type_constr BIGINT;
DECLARE @active_status_id BIGINT, @vm_width INT, @release_id BIGINT, @practice_start INT;
DECLARE @n INT = 0, @ins_prac INT = 0, @ins_prac_map INT = 0, @ins_obl INT = 0, @ins_detail INT = 0, @ins_evid INT = 0,
        @ins_pairs INT = 0, @ins_evtype INT = 0, @committed BIT = 0;
DECLARE @missing NVARCHAR(4000), @error NVARCHAR(4000);
DECLARE @upd_count TABLE(tbl NVARCHAR(60), n INT);

-- ---------------------------------------------------------------
-- Preflight
-- ---------------------------------------------------------------
IF SCHEMA_ID('GRAC_New') IS NULL
    THROW 58400, 'Schema GRAC_New is missing (or not visible to this login).', 1;
IF OBJECT_ID('GRAC_New.obligation_state_rule','U') IS NULL OR OBJECT_ID('GRAC_New.obligation_constraint_rule','U') IS NULL
   OR COL_LENGTH('GRAC_New.requirement_obligation','obligation_type_id') IS NULL
    THROW 58401, 'Obligation taxonomy tables missing. Run 026/027 first.', 1;
IF COL_LENGTH('GRAC_New.obligation_assurance_spec','trigger_mode') IS NULL OR COL_LENGTH('GRAC_New.obligation_assurance_spec','sla_days') IS NULL
    THROW 58402, 'Assurance trigger columns missing. Run 033, 034, 038 first.', 1;
IF COL_LENGTH('GRAC_New.requirement_obligation_evidence','evidence_cadence') IS NULL
    THROW 58403, 'requirement_obligation_evidence.evidence_cadence missing. Run 077 first.', 1;
IF OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NULL
   OR COL_LENGTH('GRAC_New.obligation_requirement_release_map','framework_statement_id') IS NULL
    THROW 58404, 'Obligation statement map tables missing. Run 021 and 056 first.', 1;
IF COL_LENGTH('GRAC_New.requirement','keywords') IS NULL
    THROW 58405, 'GRAC_New.requirement.keywords missing. Run 023 first.', 1;
IF @new_evidence_policy NOT IN (N'skip_flagged', N'insert_all') OR @long_text_policy NOT IN (N'truncate', N'abort')
    THROW 58406, 'Invalid @new_evidence_policy / @long_text_policy.', 1;

SELECT @type_state  = MAX(CASE WHEN type_code = N'State'         THEN obligation_type_id END),
       @type_exec   = MAX(CASE WHEN type_code = N'Execution'     THEN obligation_type_id END),
       @type_assur  = MAX(CASE WHEN type_code = N'Assurance'     THEN obligation_type_id END),
       @type_event  = MAX(CASE WHEN type_code = N'EventResponse' THEN obligation_type_id END),
       @type_constr = MAX(CASE WHEN type_code = N'Constraint'    THEN obligation_type_id END)
FROM GRAC_New.obligation_type_master WHERE status = N'Active';
IF @type_state IS NULL OR @type_exec IS NULL OR @type_assur IS NULL OR @type_event IS NULL OR @type_constr IS NULL
    THROW 58407, 'One or more obligation types missing/inactive in obligation_type_master.', 1;

SELECT TOP 1 @active_status_id = reference_option_id FROM GRAC_New.reference_option
WHERE option_group = N'status-active' AND option_value = N'Active';

SELECT @vm_width = CASE WHEN max_length = -1 THEN 2147483647 ELSE max_length / 2 END
FROM sys.columns WHERE object_id = OBJECT_ID('GRAC_New.obligation_assurance_spec') AND name = 'verification_method';

-- ---------------------------------------------------------------
-- Staging (from the workbook)
-- ---------------------------------------------------------------
CREATE TABLE #prac(
  seq INT NOT NULL PRIMARY KEY, requirement_id BIGINT NULL, is_new BIT NOT NULL, sheet_code NVARCHAR(40) NULL,
  practice_name NVARCHAR(300) NOT NULL, practice_statement NVARCHAR(MAX) NULL, objective NVARCHAR(MAX) NULL,
  keywords NVARCHAR(MAX) NULL, home_statement_id BIGINT NULL, source_reference NVARCHAR(MAX) NULL);
CREATE TABLE #prac_ctrl(practice_seq INT NOT NULL, control_reference NVARCHAR(40) NOT NULL, sheet_statement_id BIGINT NOT NULL,
  PRIMARY KEY (practice_seq, control_reference));
CREATE TABLE #obl(
  seq INT NOT NULL PRIMARY KEY, obligation_id BIGINT NULL, is_new BIT NOT NULL, sheet_obligation_no NVARCHAR(40) NOT NULL UNIQUE,
  type_code NVARCHAR(40) NOT NULL, practice_seq INT NOT NULL, requirement_id BIGINT NULL,
  obligation_name NVARCHAR(500) NOT NULL, obligation_desc NVARCHAR(MAX) NULL, keywords NVARCHAR(MAX) NULL,
  attribute NVARCHAR(1000) NULL, operator NVARCHAR(100) NULL, state_value NVARCHAR(2000) NULL, unit NVARCHAR(200) NULL,
  tolerance NVARCHAR(1000) NULL, action NVARCHAR(MAX) NULL, exec_freq_text NVARCHAR(MAX) NULL, exec_freq_option NVARCHAR(100) NULL,
  trigger_condition NVARCHAR(MAX) NULL, responsible_party NVARCHAR(MAX) NULL, due_within NVARCHAR(MAX) NULL,
  verification_method NVARCHAR(MAX) NULL, assurance_scope NVARCHAR(MAX) NULL, assurance_party NVARCHAR(MAX) NULL,
  trigger_mode NVARCHAR(40) NULL, event_domain NVARCHAR(200) NULL, event_name NVARCHAR(200) NULL, sla_days INT NULL,
  assur_freq_text NVARCHAR(MAX) NULL, assur_freq_option NVARCHAR(100) NULL, trigger_event NVARCHAR(MAX) NULL,
  response_action NVARCHAR(MAX) NULL, sla_value INT NULL, sla_unit NVARCHAR(60) NULL, escalation_path NVARCHAR(MAX) NULL,
  prohibited_condition NVARCHAR(MAX) NULL, constraint_scope NVARCHAR(MAX) NULL, exception_policy NVARCHAR(MAX) NULL,
  detail_extra NVARCHAR(MAX) NULL, validation_status NVARCHAR(200) NULL, retention NVARCHAR(500) NULL,
  exec_freq_used NVARCHAR(100) NULL, assur_freq_used NVARCHAR(100) NULL, type_id BIGINT NULL);
CREATE TABLE #ev(
  seq INT NOT NULL PRIMARY KEY, obligation_evidence_id BIGINT NULL, obl_seq INT NOT NULL, evidence_type_name NVARCHAR(160) NOT NULL,
  evidence_cadence NVARCHAR(30) NOT NULL, retention_period NVARCHAR(500) NULL, evidence_details NVARCHAR(MAX) NULL,
  sl_no NVARCHAR(200) NULL, flagged_old BIT NOT NULL, sheet NVARCHAR(40) NOT NULL, sheet_row INT NOT NULL);
CREATE TABLE #ev_seed(evidence_type_name NVARCHAR(160) NOT NULL PRIMARY KEY);

{staging}
IF (SELECT COUNT(*) FROM #prac) <> {len(P)} OR (SELECT COUNT(*) FROM #obl) <> {len(O)} OR (SELECT COUNT(*) FROM #ev) <> {len(E)}
   OR (SELECT COUNT(*) FROM #prac_ctrl) <> {len(PC)}
    THROW 58410, 'Staged row counts differ from the generated counts. The file is damaged -- regenerate it.', 1;

UPDATE o SET requirement_id = p.requirement_id,
             type_id = CASE o.type_code WHEN N'State' THEN @type_state WHEN N'Execution' THEN @type_exec WHEN N'Assurance' THEN @type_assur
                                         WHEN N'EventResponse' THEN @type_event ELSE @type_constr END
FROM #obl o JOIN #prac p ON p.seq = o.practice_seq;

-- ---------------------------------------------------------------
-- Validation against the database (abort before any write)
-- ---------------------------------------------------------------
-- 1. Every id must exist here.
SET @missing = STUFF((SELECT TOP 30 N', ' + CAST(p.requirement_id AS NVARCHAR(20)) FROM #prac p
                      WHERE p.is_new = 0 AND NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_id = p.requirement_id)
                      ORDER BY p.seq FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'requirement_id(s) not in this database: ', @missing, N'. The workbook ids belong to another database.'); THROW 58411, @error, 1; END

SET @missing = STUFF((SELECT TOP 30 N', ' + o.sheet_obligation_no + N'=' + CAST(o.obligation_id AS NVARCHAR(20)) FROM #obl o
                      WHERE o.is_new = 0 AND NOT EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation ro WHERE ro.obligation_id = o.obligation_id)
                      ORDER BY o.seq FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'obligation_id(s) not in this database: ', @missing, N'.'); THROW 58412, @error, 1; END

SET @missing = STUFF((SELECT TOP 30 N', ' + CAST(e.obligation_evidence_id AS NVARCHAR(20)) FROM #ev e
                      WHERE e.obligation_evidence_id IS NOT NULL
                        AND NOT EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation_evidence x WHERE x.obligation_evidence_id = e.obligation_evidence_id)
                      ORDER BY e.seq FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'obligation_evidence_id(s) not in this database: ', @missing, N'.'); THROW 58413, @error, 1; END

-- 2. Obligation type must match; evidence must belong to its obligation.
SET @missing = STUFF((SELECT TOP 30 N', ' + o.sheet_obligation_no FROM #obl o
                      JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = o.obligation_id
                      WHERE ro.obligation_type_id <> o.type_id ORDER BY o.seq FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Obligation Type in the database differs from the sheet for: ', @missing, N'.'); THROW 58414, @error, 1; END

SET @missing = STUFF((SELECT TOP 30 N', ' + CAST(e.obligation_evidence_id AS NVARCHAR(20)) + N' (' + o.sheet_obligation_no + N')'
                      FROM #ev e JOIN #obl o ON o.seq = e.obl_seq
                      JOIN GRAC_New.requirement_obligation_evidence x ON x.obligation_evidence_id = e.obligation_evidence_id
                      WHERE x.obligation_id <> o.obligation_id OR o.is_new = 1 ORDER BY e.seq FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Evidence id(s) that belong to another obligation: ', @missing, N'.'); THROW 58415, @error, 1; END

-- 3. No name may land on another live record.
SET @missing = STUFF((SELECT TOP 20 N'; ' + p.practice_name FROM #prac p
                      WHERE EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_name = p.practice_name AND r.status <> N'Retired'
                                     AND (p.requirement_id IS NULL OR r.requirement_id <> p.requirement_id)
                                     AND NOT EXISTS(SELECT 1 FROM #prac p2 WHERE p2.requirement_id = r.requirement_id AND p2.practice_name <> r.requirement_name))
                      FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Practice Name(s) already used by another Practice: ', @missing, N'.'); THROW 58416, @error, 1; END

SET @missing = STUFF((SELECT TOP 20 N'; ' + o.sheet_obligation_no + N' ' + o.obligation_name FROM #obl o
                      WHERE EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation ro WHERE ro.obligation_name = o.obligation_name AND ro.status <> N'Retired'
                                     AND (o.obligation_id IS NULL OR ro.obligation_id <> o.obligation_id)
                                     AND NOT EXISTS(SELECT 1 FROM #obl o2 WHERE o2.obligation_id = ro.obligation_id AND o2.obligation_name <> ro.obligation_name))
                      FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Obligation Name(s) already used by another Obligation: ', @missing, N'.'); THROW 58417, @error, 1; END

-- 4. Frequencies, events, cadence.
UPDATE #obl SET
  exec_freq_used  = CASE WHEN exec_freq_option = N'One-Time' AND NOT EXISTS(SELECT 1 FROM GRAC_New.reference_option ro
                           WHERE ro.option_group = N'frequency-types' AND ro.status = N'Active' AND ro.option_value = N'One-Time')
                         THEN @one_time_frequency_fallback ELSE exec_freq_option END,
  assur_freq_used = CASE WHEN assur_freq_option = N'One-Time' AND NOT EXISTS(SELECT 1 FROM GRAC_New.reference_option ro
                           WHERE ro.option_group = N'frequency-types' AND ro.status = N'Active' AND ro.option_value = N'One-Time')
                         THEN @one_time_frequency_fallback ELSE assur_freq_option END;

SET @missing = STUFF((SELECT DISTINCT N', ' + f.v FROM (SELECT exec_freq_used v FROM #obl UNION SELECT assur_freq_used FROM #obl) f
                      WHERE f.v IS NOT NULL AND NOT EXISTS(SELECT 1 FROM GRAC_New.reference_option ro
                            WHERE ro.option_group = N'frequency-types' AND ro.status = N'Active' AND ro.option_value = f.v)
                      FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Frequency option(s) missing from frequency-types: ', @missing, N'.'); THROW 58418, @error, 1; END

SELECT leaf.event_type_id, leaf.event_name, root.event_name AS domain_name
INTO #evt
FROM GRAC_New.event_type_master leaf
JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
WHERE leaf.status = N'Active' AND root.status = N'Active';

SET @missing = STUFF((SELECT DISTINCT N', ' + o.event_domain + N' / ' + o.event_name FROM #obl o
                      WHERE o.type_code = N'Assurance' AND o.trigger_mode = N'EventDriven'
                        AND NOT EXISTS(SELECT 1 FROM #evt ev WHERE ev.event_name = o.event_name AND ev.domain_name = o.event_domain)
                      FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Event domain / event not found or inactive in event_type_master: ', @missing, N'.'); THROW 58419, @error, 1; END
IF EXISTS(SELECT 1 FROM #obl WHERE type_code = N'Assurance' AND trigger_mode = N'Scheduled' AND assur_freq_used IS NULL)
    THROW 58420, 'A Scheduled Assurance obligation has no frequency. Fix the workbook and regenerate.', 1;

IF EXISTS(SELECT 1 FROM #ev e WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.reference_option ro
          WHERE ro.option_group = N'evidence-cadence' AND ro.status = N'Active' AND ro.option_value = e.evidence_cadence))
    THROW 58421, 'Evidence cadence Recurring / OneTime missing from reference_option group evidence-cadence. Run 077 first.', 1;

IF @long_text_policy = N'abort' AND EXISTS(SELECT 1 FROM #obl WHERE LEN(verification_method) > @vm_width)
    THROW 58422, 'Verification Method longer than its column. Set @long_text_policy = ''truncate'' or shorten it.', 1;

-- 5. Evidence types (case-insensitive name match; created when missing).
IF @seed_evidence = 1
BEGIN
  INSERT GRAC_New.evidence_type_master(evidence_type_code, evidence_type_name, display_order, is_active, entered_by)
  SELECT LEFT(UPPER(REPLACE(REPLACE(REPLACE(s.evidence_type_name, N' / ', N'-'), N' ', N'-'), N'&', N'AND')), 52)
           + CASE WHEN EXISTS(SELECT 1 FROM GRAC_New.evidence_type_master t
                              WHERE t.evidence_type_code = LEFT(UPPER(REPLACE(REPLACE(REPLACE(s.evidence_type_name, N' / ', N'-'), N' ', N'-'), N'&', N'AND')), 52))
                  THEN N'-GEN' ELSE N'' END,
         s.evidence_type_name,
         ISNULL((SELECT MAX(display_order) FROM GRAC_New.evidence_type_master), 0) + ROW_NUMBER() OVER (ORDER BY s.evidence_type_name),
         1, @by
  FROM #ev_seed s
  WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.evidence_type_master t WHERE LOWER(LTRIM(RTRIM(t.evidence_type_name))) = LOWER(s.evidence_type_name));
  SET @ins_evtype = @@ROWCOUNT;
END

SELECT s.evidence_type_name, t.evidence_type_id
INTO #evtype
FROM #ev_seed s
JOIN GRAC_New.evidence_type_master t ON LOWER(LTRIM(RTRIM(t.evidence_type_name))) = LOWER(s.evidence_type_name) AND t.is_active = 1;
IF EXISTS(SELECT 1 FROM #evtype GROUP BY evidence_type_name HAVING COUNT(*) > 1)
    THROW 58423, 'An evidence type name matches more than one active evidence_type_master row.', 1;
IF (SELECT COUNT(*) FROM #evtype) <> (SELECT COUNT(*) FROM #ev_seed)
BEGIN
  SET @missing = STUFF((SELECT N', ' + s.evidence_type_name FROM #ev_seed s WHERE NOT EXISTS(SELECT 1 FROM #evtype t WHERE t.evidence_type_name = s.evidence_type_name)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Evidence Type(s) missing or inactive: ', @missing, N'. Set @seed_evidence = 1 or activate them.');
  THROW 58424, @error, 1;
END

-- 6. An evidence type change must not give an obligation two active specs of one type.
;WITH eff AS (
  SELECT x.obligation_id, x.obligation_evidence_id, ISNULL(et.evidence_type_id, x.evidence_type_id) AS evidence_type_id, x.frequency_id
  FROM GRAC_New.requirement_obligation_evidence x
  LEFT JOIN #ev e ON e.obligation_evidence_id = x.obligation_evidence_id
  LEFT JOIN #evtype et ON et.evidence_type_name = e.evidence_type_name
  WHERE x.status = N'Active' AND x.obligation_id IN (SELECT obligation_id FROM #obl WHERE obligation_id IS NOT NULL)
)
SELECT @missing = STUFF((SELECT TOP 20 N', ' + CAST(obligation_id AS NVARCHAR(20)) FROM eff
                         GROUP BY obligation_id, evidence_type_id, frequency_id HAVING COUNT(*) > 1 FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Evidence Type change(s) would leave two active specs of one type on obligation(s): ', @missing, N'.'); THROW 58425, @error, 1; END

-- 7. Typed-detail remarks / verification method (same text as 081 builds).
DECLARE @detail TABLE(seq INT PRIMARY KEY, prov NVARCHAR(400), body NVARCHAR(MAX), vm NVARCHAR(MAX));
INSERT @detail(seq, prov, body, vm)
SELECT o.seq,
       CONCAT(N'Bulk load {mig} from ', o.sheet_obligation_no, N' (ISO/IEC 27002:2022 master ver{ver}).'),
       CONCAT(CASE WHEN o.type_code = N'Execution' THEN CONCAT(N' Sheet Execution Frequency: ', ISNULL(o.exec_freq_text, N'(none)'),
                                                               N'. Mapped to: ', ISNULL(o.exec_freq_used, N'(none)'), N'.')
                   WHEN o.type_code = N'Assurance' AND o.trigger_mode = N'Scheduled'
                        THEN CONCAT(N' Sheet Assurance Frequency: ', ISNULL(o.assur_freq_text, N'(none)'),
                                    N'. Mapped to: ', ISNULL(o.assur_freq_used, N'(none)'), N'.')
                   WHEN o.type_code = N'Assurance'
                        THEN CONCAT(N' Event driven: ', o.event_domain, N' / ', o.event_name, N', due within ', o.sla_days, N' days.')
                   ELSE N'' END,
              CASE WHEN o.detail_extra IS NULL THEN N'' ELSE CONCAT(CHAR(13), CHAR(10), o.detail_extra) END,
              CASE WHEN LEN(o.verification_method) > @vm_width
                   THEN CONCAT(CHAR(13), CHAR(10), N'Full verification method (', LEN(o.verification_method),
                               N' characters; the field holds ', @vm_width, N'): ', o.verification_method)
                   ELSE N'' END),
       CASE WHEN LEN(o.verification_method) > @vm_width THEN LEFT(o.verification_method, @vm_width - 3) + N'...'
            ELSE o.verification_method END
FROM #obl o;

-- ---------------------------------------------------------------
-- Change log of this run
-- ---------------------------------------------------------------
CREATE TABLE #chg(
  chg_id INT IDENTITY PRIMARY KEY, entity_type NVARCHAR(40) NOT NULL, entity_id BIGINT NOT NULL, record_reference NVARCHAR(300) NULL,
  tbl NVARCHAR(60) NOT NULL, row_id BIGINT NOT NULL, col NVARCHAR(128) NOT NULL, label NVARCHAR(128) NOT NULL,
  old_raw NVARCHAR(MAX) NULL, new_raw NVARCHAR(MAX) NULL, old_disp NVARCHAR(MAX) NULL, new_disp NVARCHAR(MAX) NULL);
CREATE TABLE #ins(entity_type NVARCHAR(40) NOT NULL, entity_id BIGINT NOT NULL, tbl NVARCHAR(60) NOT NULL, row_id BIGINT NOT NULL,
  note NVARCHAR(400) NULL);
CREATE TABLE #skip(ev_seq INT NOT NULL PRIMARY KEY, reason NVARCHAR(400) NOT NULL);

-- ---------------------------------------------------------------
-- A. NEW Practices (no requirement_id)
-- ---------------------------------------------------------------
IF EXISTS(SELECT 1 FROM #prac WHERE is_new = 1)
BEGIN
  -- statement links for new Practices: the sheet framework_statement_id must
  -- be the control it claims to be ('A.' prefix ignored), as 080 'id' mode.
  SET @missing = STUFF((SELECT TOP 20 N', ' + pc.control_reference FROM #prac_ctrl pc
                        WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                                         WHERE fs.framework_statement_id = pc.sheet_statement_id
                                           AND REPLACE(CAST(fs.statement_reference AS NVARCHAR(40)), N'A.', N'') = pc.control_reference)
                        FOR XML PATH('')), 1, 2, N'');
  IF @missing IS NOT NULL
  BEGIN SET @error = CONCAT(N'Control(s) of new Practices whose framework_statement_id does not match this database: ', @missing, N'.'); THROW 58430, @error, 1; END

  SELECT @practice_start = ISNULL(MAX(TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50))), 0) + 1
  FROM GRAC_New.requirement WITH (UPDLOCK, HOLDLOCK)
  WHERE requirement_code LIKE N'PR-[0-9]%' AND TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50)) IS NOT NULL;

  DECLARE @newp TABLE(requirement_id BIGINT, requirement_name NVARCHAR(300));
  ;WITH pending AS (SELECT p.*, rn = ROW_NUMBER() OVER (ORDER BY p.seq) FROM #prac p WHERE p.is_new = 1)
  INSERT GRAC_New.requirement(requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by)
  OUTPUT inserted.requirement_id, inserted.requirement_name INTO @newp
  SELECT CONCAT(N'PR-', FORMAT(@practice_start + rn - 1, N'000')), practice_name, ISNULL(practice_statement, practice_name),
         objective, keywords, N'Active', @by
  FROM pending;
  SET @ins_prac = @@ROWCOUNT;

  UPDATE p SET requirement_id = n.requirement_id FROM #prac p JOIN @newp n ON n.requirement_name = p.practice_name WHERE p.is_new = 1;
  UPDATE o SET requirement_id = p.requirement_id FROM #obl o JOIN #prac p ON p.seq = o.practice_seq WHERE o.requirement_id IS NULL;

  INSERT GRAC_New.framework_statement_requirement_map(framework_statement_id, requirement_id, status, entered_by)
  SELECT DISTINCT pc.sheet_statement_id, p.requirement_id, N'Active', @by
  FROM #prac_ctrl pc JOIN #prac p ON p.seq = pc.practice_seq;
  SET @ins_prac_map = @@ROWCOUNT;

  INSERT #ins(entity_type, entity_id, tbl, row_id, note)
  SELECT N'requirements', p.requirement_id, N'requirement', p.requirement_id, CONCAT(N'New Practice, sheet ', p.sheet_code) FROM #prac p WHERE p.is_new = 1;
END

-- ---------------------------------------------------------------
-- B. Compare every existing record with the workbook (#chg = what changes)
-- ---------------------------------------------------------------
{capture}
-- Width check before anything is written
;WITH lim AS (
  SELECT tbl = OBJECT_NAME(c.object_id), col = c.name, chars = CASE WHEN c.max_length = -1 THEN 2147483647 ELSE c.max_length / 2 END
  FROM sys.columns c WHERE OBJECTPROPERTY(c.object_id, 'SchemaId') = SCHEMA_ID('GRAC_New') AND TYPE_NAME(c.system_type_id) IN (N'nvarchar', N'varchar')
)
SELECT @missing = STUFF((SELECT TOP 20 N', ' + c.tbl + N'.' + c.col + N' row ' + CAST(c.row_id AS NVARCHAR(20))
                         + N' (' + CAST(LEN(c.new_raw) AS NVARCHAR(10)) + N'/' + CAST(l.chars AS NVARCHAR(10)) + N')'
                         FROM #chg c JOIN lim l ON l.tbl = c.tbl AND l.col = c.col
                         WHERE LEN(c.new_raw) > l.chars FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Value(s) too long for their column: ', @missing, N'. Widen the column or shorten the text.'); THROW 58450, @error, 1; END

-- ---------------------------------------------------------------
-- C. Apply: Practices, Obligation master, typed detail, evidence specs
-- ---------------------------------------------------------------
{apply}
-- ---------------------------------------------------------------
-- D. Existing obligations without an active typed detail row get one
-- ---------------------------------------------------------------
-- An existing obligation without an active typed detail row gets one.
INSERT GRAC_New.obligation_state_rule(obligation_id, attribute, operator, value, unit, tolerance, remarks, status, entered_by)
OUTPUT N'obligations', inserted.obligation_id, N'obligation_state_rule', inserted.state_rule_id, N'Typed detail added' INTO #ins
SELECT o.obligation_id, o.attribute, o.operator, o.state_value, o.unit, o.tolerance, CONCAT(d.prov, d.body), N'Active', @by
FROM #obl o JOIN @detail d ON d.seq = o.seq
WHERE o.is_new = 0 AND o.type_code = N'State'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_state_rule x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');
SET @ins_detail += @@ROWCOUNT;
INSERT GRAC_New.obligation_execution_spec(obligation_id, action, execution_frequency_id, trigger_condition, responsible_party, due_within, remarks, status, entered_by)
OUTPUT N'obligations', inserted.obligation_id, N'obligation_execution_spec', inserted.execution_spec_id, N'Typed detail added' INTO #ins
SELECT o.obligation_id, o.action, fx.reference_option_id, o.trigger_condition, o.responsible_party, o.due_within, CONCAT(d.prov, d.body), N'Active', @by
FROM #obl o JOIN @detail d ON d.seq = o.seq
LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.exec_freq_used
WHERE o.is_new = 0 AND o.type_code = N'Execution'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_execution_spec x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');
SET @ins_detail += @@ROWCOUNT;
INSERT GRAC_New.obligation_assurance_spec(obligation_id, verification_method, scope, assurance_frequency_id, assurance_party, trigger_mode, event_type_id, sla_days, remarks, status, entered_by)
OUTPUT N'obligations', inserted.obligation_id, N'obligation_assurance_spec', inserted.assurance_spec_id, N'Typed detail added' INTO #ins
SELECT o.obligation_id, d.vm, o.assurance_scope, CASE WHEN o.trigger_mode = N'EventDriven' THEN NULL ELSE fx.reference_option_id END,
       o.assurance_party, o.trigger_mode, CASE WHEN o.trigger_mode = N'EventDriven' THEN ev.event_type_id END,
       CASE WHEN o.trigger_mode = N'EventDriven' THEN o.sla_days END, CONCAT(d.prov, d.body), N'Active', @by
FROM #obl o JOIN @detail d ON d.seq = o.seq
LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.assur_freq_used
LEFT JOIN #evt ev ON ev.event_name = o.event_name AND ev.domain_name = o.event_domain
WHERE o.is_new = 0 AND o.type_code = N'Assurance'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_assurance_spec x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');
SET @ins_detail += @@ROWCOUNT;
INSERT GRAC_New.obligation_event_response(obligation_id, trigger_event, response_action, sla_value, sla_unit, escalation_path, remarks, status, entered_by)
OUTPUT N'obligations', inserted.obligation_id, N'obligation_event_response', inserted.event_response_id, N'Typed detail added' INTO #ins
SELECT o.obligation_id, o.trigger_event, o.response_action, o.sla_value, o.sla_unit, o.escalation_path, CONCAT(d.prov, d.body), N'Active', @by
FROM #obl o JOIN @detail d ON d.seq = o.seq
WHERE o.is_new = 0 AND o.type_code = N'EventResponse'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_event_response x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');
SET @ins_detail += @@ROWCOUNT;
INSERT GRAC_New.obligation_constraint_rule(obligation_id, prohibited_condition, scope, exception_policy, remarks, status, entered_by)
OUTPUT N'obligations', inserted.obligation_id, N'obligation_constraint_rule', inserted.constraint_rule_id, N'Typed detail added' INTO #ins
SELECT o.obligation_id, o.prohibited_condition, o.constraint_scope, o.exception_policy, CONCAT(d.prov, d.body), N'Active', @by
FROM #obl o JOIN @detail d ON d.seq = o.seq
WHERE o.is_new = 0 AND o.type_code = N'Constraint'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_constraint_rule x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');
SET @ins_detail += @@ROWCOUNT;

-- ---------------------------------------------------------------
-- F. NEW Obligations (no obligation_id)
-- ---------------------------------------------------------------
IF EXISTS(SELECT 1 FROM #obl WHERE is_new = 1)
BEGIN
  IF @target_release_id IS NULL
  BEGIN
    SELECT @n = COUNT(DISTINCT fs.release_id), @release_id = MAX(fs.release_id)
    FROM #obl o
    JOIN GRAC_New.framework_statement_requirement_map m ON m.requirement_id = o.requirement_id AND m.status = N'Active'
    JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = m.framework_statement_id
    WHERE o.is_new = 1;
    IF @n <> 1
      THROW 58440, 'The Practices of the new Obligations are mapped in zero or several releases. Set @target_release_id.', 1;
  END
  ELSE SET @release_id = @target_release_id;

  DECLARE @newo TABLE(obligation_id BIGINT, obligation_name NVARCHAR(500));
  INSERT GRAC_New.requirement_obligation
    (requirement_id, release_id, obligation_type_id, obligation_name, obligation_text, execution_frequency_id,
     retention_requirement, keywords, remarks, status_id, status, entered_by)
  OUTPUT inserted.obligation_id, inserted.obligation_name INTO @newo
  SELECT o.requirement_id, @release_id, o.type_id, o.obligation_name, o.obligation_desc, fx.reference_option_id, o.retention, o.keywords,
         CONCAT(N'Bulk load {mig} (ISO/IEC 27002:2022 master ver{ver}). Sheet Obligation No: ', o.sheet_obligation_no,
                N'. Practice: ', p.practice_name, N' (sheet ', p.sheet_code, N'). Validation status: ', ISNULL(o.validation_status, N'-'), N'.'),
         @active_status_id, N'Active', @by
  FROM #obl o JOIN #prac p ON p.seq = o.practice_seq
  LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.exec_freq_used
  WHERE o.is_new = 1;
  SET @ins_obl = @@ROWCOUNT;

  UPDATE o SET obligation_id = n.obligation_id FROM #obl o JOIN @newo n ON n.obligation_name = o.obligation_name WHERE o.is_new = 1;
  INSERT #ins(entity_type, entity_id, tbl, row_id, note)
  SELECT N'obligations', o.obligation_id, N'requirement_obligation', o.obligation_id, CONCAT(N'New Obligation, sheet ', o.sheet_obligation_no)
  FROM #obl o WHERE o.is_new = 1;

  INSERT GRAC_New.obligation_state_rule(obligation_id, attribute, operator, value, unit, tolerance, remarks, status, entered_by)
  SELECT o.obligation_id, o.attribute, o.operator, o.state_value, o.unit, o.tolerance, CONCAT(d.prov, d.body), N'Active', @by
  FROM #obl o JOIN @detail d ON d.seq = o.seq WHERE o.is_new = 1 AND o.type_code = N'State';
  SET @ins_detail += @@ROWCOUNT;
  INSERT GRAC_New.obligation_execution_spec(obligation_id, action, execution_frequency_id, trigger_condition, responsible_party, due_within, remarks, status, entered_by)
  SELECT o.obligation_id, o.action, fx.reference_option_id, o.trigger_condition, o.responsible_party, o.due_within, CONCAT(d.prov, d.body), N'Active', @by
  FROM #obl o JOIN @detail d ON d.seq = o.seq
  LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.exec_freq_used
  WHERE o.is_new = 1 AND o.type_code = N'Execution';
  SET @ins_detail += @@ROWCOUNT;
  INSERT GRAC_New.obligation_assurance_spec(obligation_id, verification_method, scope, assurance_frequency_id, assurance_party, trigger_mode, event_type_id, sla_days, remarks, status, entered_by)
  SELECT o.obligation_id, d.vm, o.assurance_scope, CASE WHEN o.trigger_mode = N'EventDriven' THEN NULL ELSE fx.reference_option_id END,
         o.assurance_party, o.trigger_mode, CASE WHEN o.trigger_mode = N'EventDriven' THEN ev.event_type_id END,
         CASE WHEN o.trigger_mode = N'EventDriven' THEN o.sla_days END, CONCAT(d.prov, d.body), N'Active', @by
  FROM #obl o JOIN @detail d ON d.seq = o.seq
  LEFT JOIN GRAC_New.reference_option fx ON fx.option_group = N'frequency-types' AND fx.status = N'Active' AND fx.option_value = o.assur_freq_used
  LEFT JOIN #evt ev ON ev.event_name = o.event_name AND ev.domain_name = o.event_domain
  WHERE o.is_new = 1 AND o.type_code = N'Assurance';
  SET @ins_detail += @@ROWCOUNT;
  INSERT GRAC_New.obligation_event_response(obligation_id, trigger_event, response_action, sla_value, sla_unit, escalation_path, remarks, status, entered_by)
  SELECT o.obligation_id, o.trigger_event, o.response_action, o.sla_value, o.sla_unit, o.escalation_path, CONCAT(d.prov, d.body), N'Active', @by
  FROM #obl o JOIN @detail d ON d.seq = o.seq WHERE o.is_new = 1 AND o.type_code = N'EventResponse';
  SET @ins_detail += @@ROWCOUNT;
  INSERT GRAC_New.obligation_constraint_rule(obligation_id, prohibited_condition, scope, exception_policy, remarks, status, entered_by)
  SELECT o.obligation_id, o.prohibited_condition, o.constraint_scope, o.exception_policy, CONCAT(d.prov, d.body), N'Active', @by
  FROM #obl o JOIN @detail d ON d.seq = o.seq WHERE o.is_new = 1 AND o.type_code = N'Constraint';
  SET @ins_detail += @@ROWCOUNT;

  -- statement mapping: every active statement of the Practice in the release
  CREATE TABLE #pair(obligation_id BIGINT NOT NULL, requirement_id BIGINT NOT NULL, framework_statement_id BIGINT NOT NULL,
                     PRIMARY KEY (obligation_id, framework_statement_id));
  INSERT #pair(obligation_id, requirement_id, framework_statement_id)
  SELECT DISTINCT o.obligation_id, o.requirement_id, m.framework_statement_id
  FROM #obl o
  JOIN GRAC_New.framework_statement_requirement_map m ON m.requirement_id = o.requirement_id AND m.status = N'Active'
  JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = m.framework_statement_id AND fs.release_id = @release_id
  WHERE o.is_new = 1;
  IF EXISTS(SELECT 1 FROM #obl o WHERE o.is_new = 1 AND NOT EXISTS(SELECT 1 FROM #pair p WHERE p.obligation_id = o.obligation_id))
    THROW 58441, 'A new Obligation has no statement to map to: its Practice is not mapped in the release.', 1;

  INSERT GRAC_New.obligation_framework_statement_map(obligation_id, framework_statement_id, status, entered_by)
  SELECT p.obligation_id, p.framework_statement_id, N'Active', @by FROM #pair p;
  SET @ins_pairs = @@ROWCOUNT;
  INSERT GRAC_New.obligation_requirement_release_map(obligation_id, requirement_id, release_id, framework_statement_id, status, entered_by)
  SELECT p.obligation_id, p.requirement_id, @release_id, p.framework_statement_id, N'Active', @by FROM #pair p;
END

-- ---------------------------------------------------------------
-- G. NEW evidence specs (no obligation_evidence_id)
-- ---------------------------------------------------------------
INSERT #skip(ev_seq, reason)
SELECT e.seq, N'Workbook marks the row "keep out of import until reviewed" (@new_evidence_policy = skip_flagged).'
FROM #ev e WHERE e.obligation_evidence_id IS NULL AND e.flagged_old = 1 AND @new_evidence_policy = N'skip_flagged';

INSERT #skip(ev_seq, reason)
SELECT e.seq, CONCAT(N'Obligation already has an active "', e.evidence_type_name, N'" spec (evidence id ', x.obligation_evidence_id, N').')
FROM #ev e
JOIN #obl o ON o.seq = e.obl_seq
JOIN #evtype et ON et.evidence_type_name = e.evidence_type_name
CROSS APPLY (SELECT TOP 1 x.obligation_evidence_id FROM GRAC_New.requirement_obligation_evidence x
             WHERE x.obligation_id = o.obligation_id AND x.evidence_type_id = et.evidence_type_id
               AND x.frequency_id IS NULL AND x.status = N'Active' ORDER BY x.obligation_evidence_id) x
WHERE e.obligation_evidence_id IS NULL AND NOT EXISTS(SELECT 1 FROM #skip s WHERE s.ev_seq = e.seq);

SET @missing = STUFF((SELECT TOP 20 N', ' + e.sheet + N' row ' + CAST(e.sheet_row AS NVARCHAR(10)) FROM #ev e
                      WHERE e.obligation_evidence_id IS NULL AND NOT EXISTS(SELECT 1 FROM #skip s WHERE s.ev_seq = e.seq)
                        AND LEN(e.retention_period) > (SELECT CASE WHEN c.max_length = -1 THEN 2147483647 ELSE c.max_length / 2 END FROM sys.columns c
                                                       WHERE c.object_id = OBJECT_ID('GRAC_New.requirement_obligation_evidence') AND c.name = 'retention_requirement')
                      FOR XML PATH('')), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN SET @error = CONCAT(N'Retention Period too long for new evidence row(s): ', @missing, N'.'); THROW 58451, @error, 1; END

INSERT GRAC_New.requirement_obligation_evidence
  (obligation_id, evidence_type_id, frequency_id, retention_requirement, remarks, evidence_cadence, status_id, status, entered_by)
OUTPUT N'obligations', inserted.obligation_id, N'requirement_obligation_evidence', inserted.obligation_evidence_id, N'Evidence added' INTO #ins
SELECT o.obligation_id, et.evidence_type_id, NULL, e.retention_period, e.evidence_details, e.evidence_cadence, @active_status_id, N'Active', @by
FROM #ev e
JOIN #obl o ON o.seq = e.obl_seq
JOIN #evtype et ON et.evidence_type_name = e.evidence_type_name
WHERE e.obligation_evidence_id IS NULL AND NOT EXISTS(SELECT 1 FROM #skip s WHERE s.ev_seq = e.seq);
SET @ins_evid = @@ROWCOUNT;

-- ---------------------------------------------------------------
-- Audit trail
-- ---------------------------------------------------------------
DECLARE @events TABLE(audit_event_id BIGINT, entity_type NVARCHAR(40), entity_id BIGINT);

INSERT GRAC_New.audit_trace_event(entity_type, entity_id, action_type, table_name, record_reference, remarks, before_json, after_json, status, entered_by)
OUTPUT inserted.audit_event_id, inserted.entity_type, inserted.entity_id INTO @events
SELECT k.entity_type, k.entity_id, N'Edit',
       CASE k.entity_type WHEN N'requirements' THEN N'requirement' ELSE N'requirement_obligation' END,
       (SELECT TOP 1 c.record_reference FROM #chg c WHERE c.entity_type = k.entity_type AND c.entity_id = k.entity_id),
       CONCAT(N'Bulk update: ', @tag, N' -- by id; changed fields: ',
              (SELECT COUNT(*) FROM #chg c WHERE c.entity_type = k.entity_type AND c.entity_id = k.entity_id),
              N', rows added: ', (SELECT COUNT(*) FROM #ins i WHERE i.entity_type = k.entity_type AND i.entity_id = k.entity_id), N'.'),
       (SELECT [rows] = (SELECT t = c.tbl, id = c.row_id, c = c.col, o = c.old_raw FROM #chg c
                         WHERE c.entity_type = k.entity_type AND c.entity_id = k.entity_id ORDER BY c.chg_id FOR JSON PATH, INCLUDE_NULL_VALUES)
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES),
       (SELECT [rows] = (SELECT t = c.tbl, id = c.row_id, c = c.col, n = c.new_raw FROM #chg c
                         WHERE c.entity_type = k.entity_type AND c.entity_id = k.entity_id ORDER BY c.chg_id FOR JSON PATH, INCLUDE_NULL_VALUES),
               inserted = (SELECT t = i.tbl, id = i.row_id FROM #ins i
                           WHERE i.entity_type = k.entity_type AND i.entity_id = k.entity_id FOR JSON PATH)
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES),
       N'Active', @by
FROM (SELECT entity_type, entity_id FROM #chg
      UNION SELECT i.entity_type, i.entity_id FROM #ins i
            WHERE NOT (i.entity_type = N'requirements' AND i.tbl = N'requirement')
              AND NOT (i.entity_type = N'obligations' AND i.tbl = N'requirement_obligation')
              AND NOT EXISTS(SELECT 1 FROM #ins n WHERE n.entity_type = i.entity_type AND n.entity_id = i.entity_id
                                                    AND n.tbl IN (N'requirement', N'requirement_obligation'))) k;

IF OBJECT_ID('GRAC_New.audit_trace_detail','U') IS NOT NULL
INSERT GRAC_New.audit_trace_detail(audit_event_id, field_name, old_value, new_value, entered_by)
SELECT e.audit_event_id, c.label, c.old_disp, c.new_disp, @by
FROM @events e JOIN #chg c ON c.entity_type = e.entity_type AND c.entity_id = e.entity_id
UNION ALL
SELECT e.audit_event_id, LEFT(CONCAT(i.note, N' (', i.tbl, N' ', i.row_id, N')'), 128), NULL, NULL, @by
FROM @events e JOIN #ins i ON i.entity_type = e.entity_type AND i.entity_id = e.entity_id;

INSERT GRAC_New.audit_trace_event(entity_type, entity_id, action_type, table_name, record_reference, remarks, after_json, status, entered_by)
SELECT i.entity_type, i.entity_id, N'Add', i.tbl,
       LEFT(CASE i.tbl WHEN N'requirement' THEN (SELECT CONCAT(r.requirement_code, N' - ', r.requirement_name) FROM GRAC_New.requirement r WHERE r.requirement_id = i.entity_id)
                       ELSE (SELECT ro.obligation_name FROM GRAC_New.requirement_obligation ro WHERE ro.obligation_id = i.entity_id) END, 300),
       CONCAT(N'Bulk load: ', @tag, N'. ', i.note, N'.'),
       (SELECT inserted = (SELECT t = x.tbl, id = x.row_id FROM #ins x WHERE x.entity_type = i.entity_type AND x.entity_id = i.entity_id FOR JSON PATH)
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
       N'Active', @by
FROM #ins i
WHERE (i.entity_type = N'requirements' AND i.tbl = N'requirement') OR (i.entity_type = N'obligations' AND i.tbl = N'requirement_obligation');

-- ---------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------
PRINT CONCAT(N'{fname}: ', CASE WHEN @dry_run = 1 THEN N'DRY RUN -- everything below is rolled back.' ELSE N'COMMITTING.' END);
DECLARE @r_prac INT, @r_obl INT, @r_det INT, @r_evid INT, @r_skip INT, @r_chg INT;
SELECT @r_prac = ISNULL(SUM(CASE WHEN tbl = N'requirement' THEN n END), 0),
       @r_obl  = ISNULL(SUM(CASE WHEN tbl = N'requirement_obligation' THEN n END), 0),
       @r_det  = ISNULL(SUM(CASE WHEN tbl LIKE N'obligation[_]%' THEN n END), 0),
       @r_evid = ISNULL(SUM(CASE WHEN tbl = N'requirement_obligation_evidence' THEN n END), 0)
FROM @upd_count;
SELECT @r_skip = COUNT(*) FROM #skip;
SELECT @r_chg  = COUNT(*) FROM #chg;
PRINT CONCAT(N'  Practices   : inserted ', @ins_prac, N' (statement links ', @ins_prac_map, N'), updated ', @r_prac);
PRINT CONCAT(N'  Obligations : inserted ', @ins_obl, N' (statement pairs ', @ins_pairs, N'), master rows updated ', @r_obl,
             N', typed detail rows updated ', @r_det, N', typed detail rows added ', @ins_detail);
PRINT CONCAT(N'  Evidence    : updated ', @r_evid, N', inserted ', @ins_evid, N', skipped ', @r_skip, N'; evidence types created ', @ins_evtype);
PRINT CONCAT(N'  Fields changed in total: ', @r_chg);

SELECT Section = N'1. Changed fields -- summary', c.tbl, field = CASE WHEN c.tbl = N'requirement_obligation_evidence'
              THEN SUBSTRING(c.label, CHARINDEX(N' - ', c.label) + 3, 128) ELSE c.label END,
       rows_changed = COUNT(*)
FROM #chg c GROUP BY c.tbl, CASE WHEN c.tbl = N'requirement_obligation_evidence' THEN SUBSTRING(c.label, CHARINDEX(N' - ', c.label) + 3, 128) ELSE c.label END
ORDER BY c.tbl, 3;

SELECT Section = N'2. Changed fields -- detail', c.entity_type, c.entity_id, c.record_reference, c.tbl, c.row_id, field = c.label,
       old_value = c.old_disp, new_value = c.new_disp
FROM #chg c ORDER BY c.entity_type, c.entity_id, c.chg_id;

SELECT Section = N'3. Rows inserted', i.entity_type, i.entity_id, i.tbl, i.row_id, i.note FROM #ins i ORDER BY i.entity_type, i.entity_id, i.tbl;

SELECT Section = N'4. Evidence rows NOT inserted', e.sheet, sheet_row = e.sheet_row, o.sheet_obligation_no, o.obligation_id,
       e.evidence_type_name, s.reason, evidence_description = LEFT(e.evidence_details, 300)
FROM #skip s JOIN #ev e ON e.seq = s.ev_seq JOIN #obl o ON o.seq = e.obl_seq ORDER BY e.sheet, e.sheet_row;

SELECT Section = N'5. Retired / inactive records that were updated (status left as is)', c.entity_type, c.entity_id, c.record_reference,
       status = COALESCE((SELECT r.status FROM GRAC_New.requirement r WHERE c.entity_type = N'requirements' AND r.requirement_id = c.entity_id),
                         (SELECT ro.status FROM GRAC_New.requirement_obligation ro WHERE c.entity_type = N'obligations' AND ro.obligation_id = c.entity_id))
FROM (SELECT DISTINCT entity_type, entity_id, record_reference FROM #chg) c
WHERE COALESCE((SELECT r.status FROM GRAC_New.requirement r WHERE c.entity_type = N'requirements' AND r.requirement_id = c.entity_id),
               (SELECT ro.status FROM GRAC_New.requirement_obligation ro WHERE c.entity_type = N'obligations' AND ro.obligation_id = c.entity_id)) <> N'Active';

IF @dry_run = 1
BEGIN
  ROLLBACK TRANSACTION;
  PRINT N'DRY RUN complete -- rolled back, nothing changed. Set @dry_run = 0 to apply.';
END
ELSE
BEGIN
  COMMIT TRANSACTION;
  SET @committed = 1;
  PRINT N'{fname} committed.';
END
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  PRINT N'{fname} FAILED and was rolled back. Nothing changed.';
  THROW;
END CATCH
GO
"""

    rb = f"""/* =====================================================================
   {fname}_rollback.sql -- undo what {fname}.sql committed

   Reads {fname}'s own audit trail (events after the last rollback marker):
     'Edit' events  before_json holds the raw old value of every field the
                    run changed: each is written back. Rows the run added to
                    existing records (typed detail, evidence) are set
                    Inactive.
     'Add'  events  Practices / Obligations the run inserted are Retired,
                    with their typed detail, evidence and statement links.
   Where a field was changed by several runs, the oldest value is restored.
   Evidence types the run created are left in place.
   A marker event is written so a second rollback does nothing.
   GENERATED by database/tools/generate_iso27002_id_upsert.py.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
IF OBJECT_ID('tempdb..#ev_scope') IS NOT NULL DROP TABLE #ev_scope;
IF OBJECT_ID('tempdb..#undo_upd') IS NOT NULL DROP TABLE #undo_upd;
IF OBJECT_ID('tempdb..#undo_ins') IS NOT NULL DROP TABLE #undo_ins;
GO
BEGIN TRY
BEGIN TRANSACTION;
DECLARE @by NVARCHAR(100) = N'build@grac.in';
DECLARE @tag NVARCHAR(200) = N'{tag}';
DECLARE @marker BIGINT, @n_upd INT = 0, @n_ins INT = 0, @n_ent INT = 0;

SELECT @marker = ISNULL(MAX(audit_event_id), 0) FROM GRAC_New.audit_trace_event WHERE remarks = CONCAT(N'Rollback: ', @tag, N'.');

SELECT audit_event_id, entity_type, entity_id, action_type, before_json, after_json
INTO #ev_scope
FROM GRAC_New.audit_trace_event
WHERE audit_event_id > @marker
  AND (remarks LIKE N'Bulk update: ' + @tag + N'%' OR remarks LIKE N'Bulk load: ' + @tag + N'%');

-- oldest old value per (table, row, column)
SELECT j.t, j.id, j.c, j.o
INTO #undo_upd
FROM (SELECT j.t, j.id, j.c, j.o, rn = ROW_NUMBER() OVER (PARTITION BY j.t, j.id, j.c ORDER BY s.audit_event_id)
      FROM #ev_scope s
      CROSS APPLY OPENJSON(s.before_json, '$.rows') WITH (t NVARCHAR(60) '$.t', id BIGINT '$.id', c NVARCHAR(128) '$.c', o NVARCHAR(MAX) '$.o') j
      WHERE s.action_type = N'Edit') j
WHERE j.rn = 1;

SELECT DISTINCT j.t, j.id, s.action_type
INTO #undo_ins
FROM #ev_scope s
CROSS APPLY OPENJSON(s.after_json, '$.inserted') WITH (t NVARCHAR(60) '$.t', id BIGINT '$.id') j;

-- rows added to existing records
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement_obligation_evidence x JOIN #undo_ins u ON u.t = N'requirement_obligation_evidence' AND u.id = x.obligation_evidence_id WHERE x.status = N'Active';
SET @n_ins += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_state_rule x JOIN #undo_ins u ON u.t = N'obligation_state_rule' AND u.id = x.state_rule_id WHERE x.status = N'Active';
SET @n_ins += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_execution_spec x JOIN #undo_ins u ON u.t = N'obligation_execution_spec' AND u.id = x.execution_spec_id WHERE x.status = N'Active';
SET @n_ins += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_assurance_spec x JOIN #undo_ins u ON u.t = N'obligation_assurance_spec' AND u.id = x.assurance_spec_id WHERE x.status = N'Active';
SET @n_ins += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_event_response x JOIN #undo_ins u ON u.t = N'obligation_event_response' AND u.id = x.event_response_id WHERE x.status = N'Active';
SET @n_ins += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_constraint_rule x JOIN #undo_ins u ON u.t = N'obligation_constraint_rule' AND u.id = x.constraint_rule_id WHERE x.status = N'Active';
SET @n_ins += @@ROWCOUNT;


-- field values (after the added rows are out of the way, so no unique index clash)
{rollback_updates(S)}

-- Obligations the run inserted: retire with everything hanging off them
UPDATE m SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_requirement_release_map m JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = m.obligation_id WHERE m.status = N'Active';
UPDATE m SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_framework_statement_map m JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = m.obligation_id WHERE m.status = N'Active';
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement_obligation_evidence x JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = x.obligation_id WHERE x.status = N'Active';
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_state_rule x JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = x.obligation_id WHERE x.status = N'Active';
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_execution_spec x JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = x.obligation_id WHERE x.status = N'Active';
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_assurance_spec x JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = x.obligation_id WHERE x.status = N'Active';
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_event_response x JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = x.obligation_id WHERE x.status = N'Active';
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_constraint_rule x JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = x.obligation_id WHERE x.status = N'Active';
UPDATE ro SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement_obligation ro JOIN #undo_ins u ON u.t = N'requirement_obligation' AND u.id = ro.obligation_id WHERE ro.status <> N'Retired';
SET @n_ent += @@ROWCOUNT;

-- Practices the run inserted
UPDATE m SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.framework_statement_requirement_map m JOIN #undo_ins u ON u.t = N'requirement' AND u.id = m.requirement_id WHERE m.status = N'Active';
UPDATE r SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement r JOIN #undo_ins u ON u.t = N'requirement' AND u.id = r.requirement_id WHERE r.status <> N'Retired';
SET @n_ent += @@ROWCOUNT;

INSERT GRAC_New.audit_trace_event(entity_type, entity_id, action_type, table_name, record_reference, remarks, status, entered_by)
VALUES (N'migration', 0, N'Rollback', NULL, N'{fname}', CONCAT(N'Rollback: ', @tag, N'.'), N'Active', @by);

COMMIT TRANSACTION;
PRINT CONCAT(N'{fname} rollback complete. Field values restored: ', @n_upd, N'; added rows deactivated: ', @n_ins,
             N'; inserted Practices/Obligations retired: ', @n_ent, N'.');
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  PRINT N'{fname} rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
"""
    return fname, sql, rb


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('workbook')
    ap.add_argument('--migration', default='084')
    ap.add_argument('--version', default='1.9')
    ap.add_argument('--out-dir', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
    a = ap.parse_args()

    data = build(a.workbook)
    fname, sql, rb = render(data, a.migration, a.version, os.path.basename(a.workbook))
    os.makedirs(a.out_dir, exist_ok=True)
    for name, text in ((fname + '.sql', sql), (fname + '_rollback.sql', rb)):
        with open(os.path.join(a.out_dir, name), 'w', encoding='utf-8-sig', newline='\r\n') as fh:
            fh.write(text)
    rep = [f'{fname} -- generator report', f'Workbook: {os.path.basename(a.workbook)}', '']
    rep.append(f"Practices {len(data['practices'])}, Obligations {len(data['obligations'])}, Evidence specs {len(data['evidence'])}")
    for sec, lines in data['notes'].items():
        rep.append('')
        rep.append(f'== {sec} ({len(lines)})')
        rep.extend('  ' + l for l in lines)
    with open(os.path.join(a.out_dir, fname + '_generator_report.txt'), 'w', encoding='utf-8', newline='\r\n') as fh:
        fh.write('\n'.join(rep) + '\n')
    print(f'Wrote {fname}.sql, {fname}_rollback.sql, {fname}_generator_report.txt to {os.path.abspath(a.out_dir)}')
    for sec, lines in data['notes'].items():
        print(f'  {sec}: {len(lines)}')


if __name__ == '__main__':
    main()
