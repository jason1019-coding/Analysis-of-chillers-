"""
Loads chiller_data.csv into a SQLite database and runs every query in queries.sql.
Python only loads data and prints results; all the analysis is SQL.
"""
import csv
import re
import sqlite3

conn = sqlite3.connect("chiller.db")
cur = conn.cursor()

# --- Load CSV into the raw_readings table ---
cur.execute("DROP TABLE IF EXISTS raw_readings")
cur.execute("""
    CREATE TABLE raw_readings (
        date TEXT, chiller TEXT, cooling_load_rt REAL,
        power_kw REAL, outlet_temp_c REAL, turbidity_ntu REAL
    )
""")
with open("chiller_data.csv", newline="") as f:
    reader = csv.DictReader(f)
    rows = [
        (r["date"], r["chiller"], float(r["cooling_load_rt"]),
         float(r["power_kw"]) if r["power_kw"] != "" else None,   # blank -> NULL
         float(r["outlet_temp_c"]), float(r["turbidity_ntu"]))
        for r in reader
    ]
cur.executemany("INSERT INTO raw_readings VALUES (?,?,?,?,?,?)", rows)
conn.commit()

# --- Split queries.sql into named sections ---
sql_text = open("queries.sql").read()
sections = re.split(r"^-- name: (\w+)\s*$", sql_text, flags=re.MULTILINE)
# sections = [preamble, name1, body1, name2, body2, ...]

def show(cursor):
    cols = [d[0] for d in cursor.description]
    data = cursor.fetchall()
    widths = [max(len(str(c)), *(len(str(r[i])) for r in data)) for i, c in enumerate(cols)]
    print("  " + " | ".join(str(c).ljust(w) for c, w in zip(cols, widths)))
    print("  " + "-+-".join("-" * w for w in widths))
    for r in data:
        print("  " + " | ".join(str(v).ljust(w) for v, w in zip(r, widths)))

for name, body in zip(sections[1::2], sections[2::2]):
    if name == "00_setup":
        conn.executescript(body)          # creates the views, prints nothing
        print("Views created.\n")
        continue
    print(f"== {name} ==")
    show(conn.execute(body))
    print()

conn.close()