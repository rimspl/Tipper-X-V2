#!/usr/bin/env python3
"""Fix negative tyre-life mathematics in the GRN source workbooks.

Rules:
- Open run (removed km blank / 0 / null) -> life = 0.
- Completed run (removed >= fitted) -> life = removed - fitted.
- Missing fitted km -> flag, do not invent.
- Removed < fitted -> flag, do not invent.
- Tyre total = sum of completed runs only (open runs contribute 0).

Run block layout (Rebutton / MRF, 1-based columns, k = 1-based run index):
  start      = 5 + 9 * (k - 1)
  axle       = start
  fitted_dt  = start + 1
  fitted_km  = start + 2
  reason     = start + 3
  removed_dt = start + 4
  removed_km = start + 5
  life       = start + 6
Tyre total is written to column 120.
"""

import os
import openpyxl

BASE = r"D:\DX_User\Data_Abhishek\Abhishek\Dynahaul given by Amit sir 15july\Tipper demo\GRN data given by Chaudhary"
AUDIT = os.path.join(BASE, "GRN_Data_Audit_2026-12-09.xlsx")
LIFE_START = 5
BLOCK_STRIDE = 9
TOTAL_COL = 120

AUDIT_COLUMNS = [
    "source_file", "sheet", "row", "tyre_no", "run_no", "fit_km", "removed_km",
    "old_life", "new_life", "old_total", "new_total", "action", "note",
]


def is_blank(v):
    if v is None:
        return True
    if isinstance(v, (int, float)):
        return v == 0
    if isinstance(v, str):
        return v.strip() == ""
    return False


def audit_add(audit_rows, source_file, sheet_name, row, tyre_no, run_no, fit, rem, old_life, new_life, old_total, new_total, action, note):
    audit_rows.append({
        "source_file": source_file,
        "sheet": sheet_name,
        "row": row,
        "tyre_no": tyre_no,
        "run_no": run_no,
        "fit_km": fit,
        "removed_km": rem,
        "old_life": old_life,
        "new_life": new_life,
        "old_total": old_total,
        "new_total": new_total,
        "action": action,
        "note": note,
    })


def block_is_present(axle, life):
    if axle is not None and str(axle).strip() != "":
        return True
    if isinstance(life, (int, float)) and life != 0:
        return True
    return False


def fix_runs(path, source_name, sheet_name, audit_rows, repair=False):
    wb = openpyxl.load_workbook(path, data_only=False)
    ws = wb[sheet_name]
    max_row = ws.max_row
    stats = {"life_changed": 0, "total_changed": 0, "open_to_zero": 0, "flagged": 0, "runs": 0}

    for r in range(1, max_row + 1):
        if r <= 2:
            continue
        tyre_no = ws.cell(row=r, column=2).value
        if tyre_no is None or str(tyre_no).strip() == "":
            continue

        blocks = []
        k = 1
        while True:
            start = LIFE_START + BLOCK_STRIDE * (k - 1)
            axle = ws.cell(row=r, column=start).value
            life_cell = ws.cell(row=r, column=start + 6).value
            if not block_is_present(axle, life_cell):
                break
            blocks.append((k, start, life_cell))
            k += 1

        completed = []
        for (k, start, old_life) in blocks:
            fit_km = ws.cell(row=r, column=start + 2).value
            rem_km = ws.cell(row=r, column=start + 5).value
            old_total = ws.cell(row=r, column=TOTAL_COL).value

            if repair:
                new_life = old_life
                action = "ok"
                note = ""
                fitv = ws.cell(row=r, column=start + 2).value
                remv = ws.cell(row=r, column=start + 5).value
                if isinstance(new_life, (int, float)) and new_life < 0:
                    new_life = None
                    action = "flag: negative life (direction reversed?)"
                    note = "life negative; possible column swap"
                if action != "ok":
                    stats["flagged"] += 1
                    audit_add(audit_rows, source_name, sheet_name, r, tyre_no, k, fitv, remv, old_life, new_life, old_total, old_total, action, note)
                continue

            if is_blank(rem_km):
                new_life = 0
                action = "open run -> 0"
                stats["open_to_zero"] += 1
            elif is_blank(fit_km):
                new_life = None
                action = "flag: missing fitment km"
                stats["flagged"] += 1
            elif isinstance(rem_km, (int, float)) and isinstance(fit_km, (int, float)) and rem_km < fit_km:
                new_life = None
                action = "flag: removed < fitted"
                stats["flagged"] += 1
            else:
                new_life = float(rem_km) - float(fit_km)
                action = "recomputed"

            if new_life != old_life:
                stats["life_changed"] += 1
                ws.cell(row=r, column=start + 6, value=new_life)
            if new_life is not None and action not in ("flag: missing fitment km", "flag: removed < fitted"):
                completed.append(new_life)
            audit_add(audit_rows, source_name, sheet_name, r, tyre_no, k, fit_km, rem_km, old_life, new_life, old_total, old_total, action, "run block k=" + str(k))

        new_total = sum(completed) if completed else 0
        old_total = ws.cell(row=r, column=TOTAL_COL).value
        if new_total != old_total:
            stats["total_changed"] += 1
            ws.cell(row=r, column=TOTAL_COL, value=new_total)

        for (k, start, old_life) in blocks:
            stats["runs"] += 1

    wb.save(path)
    return stats


def main():
    audit_rows = []
    stats = {}

    for name, sheet in [("Rebutton 2026.xlsx", "Sheet1"), ("MRF seal fitting data.xlsx", "Sheet1")]:
        s = fix_runs(os.path.join(BASE, name), name, sheet, audit_rows)
        stats[name] = s

    wb = openpyxl.load_workbook(os.path.join(BASE, "Tyres monthly Details Repair 26.xlsx"), data_only=True)
    ws = wb["2026"]
    max_row = ws.max_row
    flagged_rows = []
    for r in range(2, max_row + 1):
        life = ws.cell(row=r, column=13).value
        fit = ws.cell(row=r, column=12).value
        if isinstance(life, (int, float)) and life < 0:
            flagged_rows.append((r, life, fit, ws.cell(row=r, column=9).value))
        elif is_blank(fit) and isinstance(life, (int, float)) and life != 0:
            flagged_rows.append((r, life, fit, ws.cell(row=r, column=9).value))
    stats["Repair_flags"] = flagged_rows
    wb.close()

    awb = openpyxl.Workbook()
    ws_a = awb.active
    ws_a.title = "GRN_Data_Audit"
    ws_a.append(AUDIT_COLUMNS)
    for row in audit_rows:
        ws_a.append([row[c] for c in AUDIT_COLUMNS])
    awb.save(AUDIT)

    print("STATS:", stats)
    print("AUDIT ROWS:", len(audit_rows))
    print("REPAIR FLAGS:", flagged_rows)


if __name__ == "__main__":
    main()
