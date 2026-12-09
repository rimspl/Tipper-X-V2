#!/usr/bin/env python3
"""DB cleanup via PostgREST service_role (no DDL). Backs up first, logs every action.

Steps (site-scoped):
 1. Backup tyres/activity/fuel JSON to mails/audit_20261209/
 2. Adopt 80 historical MRF tyres (tyre-cards.json keys) -> site, Scrapped, unmounted
 3. Delete same-day fitment/removal artifacts (backed up in step 1)
 4. Recompute removal life = removal.meter - latest prior fitment.meter (where <=0)
 5. Null corrupt readings: odometer>1e6, zero odometer on insp/pressure, rtd out of 0..100,
    zero/negative PSI placeholders on pressure/inspection rows
 6. Delete exact-duplicate activity rows (keep earliest created_at)
 7. Recompute tyres.total_life_run = sum(valid removal life)
"""
import json, os, sys, urllib.request, urllib.parse, urllib.error
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AUDIT_DIR = os.path.join(ROOT, "mails", "audit_20261209")
SITE = "f8d09fa7-04e9-4429-b394-b969f1ea9a66"

cfg = {}
for line in open(os.path.join(ROOT, ".env"), encoding="utf-8", errors="ignore"):
    line = line.strip()
    if not line or line.startswith("#") or "=" not in line:
        continue
    k, v = line.split("=", 1)
    cfg[k.strip()] = v.strip().strip('"').strip("'")
BASE = cfg["SUPABASE_URL"].rstrip("/")
KEY = cfg["SUPABASE_SERVICE_ROLE_KEY"]
H = {"apikey": KEY, "Authorization": "Bearer " + KEY, "Accept": "application/json", "Content-Type": "application/json"}

log = []
def note(action, detail):
    log.append({"action": action, "detail": detail})
    print(f"[{action}] {detail}", flush=True)

def req(method, path, params=None, body=None, prefer=None):
    url = BASE + "/rest/v1/" + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    headers = dict(H)
    if prefer:
        headers["Prefer"] = prefer
    data = json.dumps(body).encode() if body is not None else None
    r = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(r, timeout=120) as resp:
        raw = resp.read().decode()
        return json.loads(raw) if raw else None

def get_all(table, select):
    out, off = [], 0
    while True:
        rows = req("GET", table, {"select": select, "limit": 1000, "offset": off})
        out += rows
        if len(rows) < 1000:
            break
        off += 1000
    return out

def chunks(seq, n):
    for i in range(0, len(seq), n):
        yield seq[i:i+n]

def patch_table(table, params, body):
    return req("PATCH", table, params, body, prefer="return=minimal")

def main():
    os.makedirs(AUDIT_DIR, exist_ok=True)
    tyres = get_all("tyres", "id,tyre_no,site_id,status,current_vehicle_id,total_life_run,created_at")
    acts = get_all("tyre_activity_log", "id,tyre_id,vehicle_id,activity_type,activity_date,meter_reading,rtd1,rtd2,psi_found,psi_corrected,life_achieved_in_this_run,removal_reason,created_at,position")
    fuel = get_all("fuel_trip_entries", "id,site_id,vehicle_id,entry_date,total_kms,total_fuel_consumed")
    json.dump({"tyres": tyres}, open(os.path.join(AUDIT_DIR, "backup_tyres.json"), "w"))
    json.dump({"activity": acts}, open(os.path.join(AUDIT_DIR, "backup_activity.json"), "w"))
    json.dump({"fuel": fuel}, open(os.path.join(AUDIT_DIR, "backup_fuel.json"), "w"))
    note("backup", f"tyres={len(tyres)} activity={len(acts)} fuel={len(fuel)}")

    cards_path = os.path.join(ROOT, "manager", "src", "data", "tyre-cards.json")
    cards = json.load(open(cards_path, encoding="utf-8"))
    hist_nos = [k for k in cards.keys()]
    hist_ids = [t["id"] for t in tyres if t["tyre_no"] in set(hist_nos) and not t.get("site_id")]
    # adopt in chunks by tyre_no list (unique per chunk to keep URL short)
    for chunk in chunks(hist_nos, 20):
        patch_table("tyres", {"tyre_no": "in.(" + ",".join(chunk) + ")", "site_id": "is.null"},
                    {"site_id": SITE, "status": "Scrapped", "current_vehicle_id": None})
    note("adopt_history", f"requested={len(hist_nos)} candidate_ids={len(hist_ids)}")

    site_ids = set(t["id"] for t in tyres if t.get("site_id") == SITE) | set(hist_ids)
    site_acts = [a for a in acts if a["tyre_id"] in site_ids]

    # same-day artifacts
    fit_dates = defaultdict(set)
    for a in site_acts:
        if a["activity_type"] == "FITMENT":
            fit_dates[a["tyre_id"]].add(a["activity_date"])
    sameday = [a for a in site_acts if a["activity_type"] == "REMOVAL" and a["activity_date"] in fit_dates.get(a["tyre_id"], set())]
    if sameday:
        for chunk in chunks([a["id"] for a in sameday], 50):
            req("DELETE", "tyre_activity_log", {"id": "in.(" + ",".join(chunk) + ")"})
    note("delete_sameday_removals", f"count={len(sameday)}")
    dead = set(a["id"] for a in sameday)
    site_acts = [a for a in site_acts if a["id"] not in dead]

    # recompute life
    fit_by_tyre = defaultdict(list)
    for a in site_acts:
        if a["activity_type"] == "FITMENT" and a.get("meter_reading") is not None:
            fit_by_tyre[a["tyre_id"]].append(a)
    for v in fit_by_tyre.values():
        v.sort(key=lambda x: (x["activity_date"], x["created_at"] or ""))
    fixed = 0
    life_by_tyre = defaultdict(int)
    for a in site_acts:
        if a["activity_type"] != "REMOVAL":
            continue
        prior = [f for f in fit_by_tyre.get(a["tyre_id"], []) if f["activity_date"] <= a["activity_date"]]
        life = None
        if prior and a.get("meter_reading") is not None:
            cand = a["meter_reading"] - prior[-1]["meter_reading"]
            if cand >= 0 and a["activity_date"] > prior[-1]["activity_date"]:
                life = cand
        cur = a.get("life_achieved_in_this_run") or 0
        if life is not None and cur <= 0:
            patch_table("tyre_activity_log", {"id": "eq." + a["id"]}, {"life_achieved_in_this_run": life})
            a["life_achieved_in_this_run"] = life
            fixed += 1
        if (a.get("life_achieved_in_this_run") or 0) > 0:
            life_by_tyre[a["tyre_id"]] += a["life_achieved_in_this_run"]
    note("recompute_life", f"filled={fixed}")

    # corrupt readings -> null (by id chunks)
    def null_fields(pred, body, label):
        ids = [a["id"] for a in site_acts if pred(a)]
        for chunk in chunks(ids, 50):
            patch_table("tyre_activity_log", {"id": "in.(" + ",".join(chunk) + ")"}, body)
        note(label, f"count={len(ids)}")
        return ids

    null_fields(lambda a: (a.get("meter_reading") or 0) > 1000000, {"meter_reading": None}, "null_odometer_gt_1m")
    null_fields(lambda a: a["activity_type"] in ("INSPECTION", "PRESSURE_CHECK") and a.get("meter_reading") == 0, {"meter_reading": None}, "null_zero_odometer")
    def rtd_bad(a):
        return (a.get("rtd1") is not None and not (0 <= a["rtd1"] <= 100)) or (a.get("rtd2") is not None and not (0 <= a["rtd2"] <= 100))
    # handled per-field below via two passes
    ids1 = [a["id"] for a in site_acts if a.get("rtd1") is not None and not (0 <= a["rtd1"] <= 100)]
    for chunk in chunks(ids1, 50):
        patch_table("tyre_activity_log", {"id": "in.(" + ",".join(chunk) + ")"}, {"rtd1": None})
    ids2 = [a["id"] for a in site_acts if a.get("rtd2") is not None and not (0 <= a["rtd2"] <= 100)]
    for chunk in chunks(ids2, 50):
        patch_table("tyre_activity_log", {"id": "in.(" + ",".join(chunk) + ")"}, {"rtd2": None})
    note("null_rtd_range", f"rtd1={len(ids1)} rtd2={len(ids2)}")
    null_fields(lambda a: a["activity_type"] in ("PRESSURE_CHECK", "INSPECTION") and (a.get("psi_found") or 0) <= 0 and (a.get("psi_corrected") or 0) <= 0 and (a.get("psi_found") is not None or a.get("psi_corrected") is not None),
                {"psi_found": None, "psi_corrected": None}, "null_zero_psi")

    # dedupe exact duplicates (keep earliest created_at)
    seen = {}
    dup_ids = []
    for a in sorted(site_acts, key=lambda x: (x["created_at"] or "", x["id"])):
        key = (a["tyre_id"], a["activity_type"], a["activity_date"], a.get("meter_reading"), a.get("rtd1"), a.get("rtd2"), a.get("psi_found"), a.get("psi_corrected"))
        if key in seen:
            dup_ids.append(a["id"])
        else:
            seen[key] = a["id"]
    for chunk in chunks(dup_ids, 50):
        req("DELETE", "tyre_activity_log", {"id": "in.(" + ",".join(chunk) + ")"})
    note("delete_duplicates", f"count={len(dup_ids)}")

    # total_life_run rollup for all site tyres (incl adopted)
    n = 0
    for tid in site_ids:
        patch_table("tyres", {"id": "eq." + tid}, {"total_life_run": int(life_by_tyre.get(tid, 0))})
        n += 1
    note("rollup_total_life", f"tyres={n}")

    json.dump(log, open(os.path.join(AUDIT_DIR, "cleanup_log.json"), "w"), indent=1)
    print("DONE")

if __name__ == "__main__":
    main()
