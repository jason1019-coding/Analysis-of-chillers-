-- Chiller efficiency analysis, written in SQL (SQLite).
-- Runs on top of the table raw_readings, loaded from chiller_data.csv by run_sql.py.
-- Simulated data. Constants used: filtration date 2024-08-28, 45-day baseline,
-- 3% alert threshold, S$0.30/kWh tariff (assumption).

-- name: 00_setup

-- Step 1: efficiency metric. Drop rows with missing power readings.
DROP VIEW IF EXISTS readings;
CREATE VIEW readings AS
SELECT date, chiller, cooling_load_rt, power_kw, outlet_temp_c, turbidity_ntu,
       power_kw * 1.0 / cooling_load_rt AS kw_per_rt          -- kW per refrigeration ton
FROM raw_readings
WHERE power_kw IS NOT NULL;

-- Step 2: for each day, average of the 14 surrounding days (excluding that day itself).
-- Window = 7 rows before and 7 rows after, per chiller, ordered by date.
DROP VIEW IF EXISTS readings_flagged;
CREATE VIEW readings_flagged AS
SELECT *,
       (SUM(kw_per_rt) OVER w - kw_per_rt) / (COUNT(*) OVER w - 1) AS neighbour_avg
FROM readings
WINDOW w AS (PARTITION BY chiller ORDER BY date
             ROWS BETWEEN 7 PRECEDING AND 7 FOLLOWING);

-- Step 3: treat a day as a spike if it is >10% above its neighbours, and remove it.
DROP VIEW IF EXISTS clean;
CREATE VIEW clean AS
SELECT * FROM readings_flagged
WHERE kw_per_rt <= 1.10 * neighbour_avg;

-- Step 4: 14-day rolling average of efficiency per chiller.
DROP VIEW IF EXISTS trend;
CREATE VIEW trend AS
SELECT *,
       AVG(kw_per_rt) OVER w AS kw_per_rt_14d,
       COUNT(*)       OVER w AS n14
FROM clean
WINDOW w AS (PARTITION BY chiller ORDER BY date
             ROWS BETWEEN 13 PRECEDING AND CURRENT ROW);

-- Step 5: healthy baseline = average efficiency over each chiller's first 45 days.
DROP VIEW IF EXISTS baseline;
CREATE VIEW baseline AS
SELECT chiller, AVG(kw_per_rt) AS baseline_kw_per_rt
FROM clean
WHERE date < date((SELECT MIN(date) FROM clean), '+45 days')
GROUP BY chiller;

-- Step 6: how far each day's 14-day average sits above baseline (0.03 = 3% worse).
DROP VIEW IF EXISTS trend_pct;
CREATE VIEW trend_pct AS
SELECT t.*,
       t.kw_per_rt_14d / b.baseline_kw_per_rt - 1 AS pct_vs_baseline
FROM trend t
JOIN baseline b USING (chiller)
WHERE t.n14 >= 7;                                  -- need at least a week of history

-- name: 01_data_quality
SELECT
    (SELECT COUNT(*) FROM raw_readings)                                  AS total_rows,
    (SELECT COUNT(*) FROM raw_readings WHERE power_kw IS NULL)           AS missing_power,
    (SELECT COUNT(*) FROM readings) - (SELECT COUNT(*) FROM clean)       AS spikes_removed;

-- name: 02_degradation_by_chiller
-- Peak degradation and first alert date before filtration, per chiller.
SELECT t.chiller,
       ROUND(b.baseline_kw_per_rt, 3)                        AS baseline_kw_per_rt,
       ROUND(MAX(t.pct_vs_baseline) * 100, 1)                AS peak_degradation_pct,
       MIN(CASE WHEN t.pct_vs_baseline > 0.03 THEN t.date END) AS first_alert_date
FROM trend_pct t
JOIN baseline b USING (chiller)
WHERE t.date < '2024-08-28'
GROUP BY t.chiller
ORDER BY t.chiller;

-- name: 03_root_cause_correlation
-- SQLite has no CORR() function, so Pearson's r is built from averages:
--   r = ( E[xy] - E[x]E[y] ) / sqrt( Var(x) * Var(y) )
SELECT 'turbidity_ntu' AS indicator,
       ROUND( (AVG(x*y) - AVG(x)*AVG(y))
              / SQRT((AVG(x*x) - AVG(x)*AVG(x)) * (AVG(y*y) - AVG(y)*AVG(y))), 2) AS r
FROM (SELECT turbidity_ntu AS x, pct_vs_baseline AS y
      FROM trend_pct WHERE date < '2024-08-28')
UNION ALL
SELECT 'outlet_temp_c',
       ROUND( (AVG(x*y) - AVG(x)*AVG(y))
              / SQRT((AVG(x*x) - AVG(x)*AVG(x)) * (AVG(y*y) - AVG(y)*AVG(y))), 2)
FROM (SELECT outlet_temp_c AS x, pct_vs_baseline AS y
      FROM trend_pct WHERE date < '2024-08-28');

-- name: 04_before_after_filtration
-- 60 days before vs 60 days after, per chiller.
WITH windowed AS (
    SELECT chiller, cooling_load_rt, kw_per_rt,
           CASE WHEN date < '2024-08-28' THEN 'before' ELSE 'after' END AS period
    FROM clean
    WHERE date >= date('2024-08-28', '-60 days')
      AND date <  date('2024-08-28', '+60 days')
),
summary AS (
    SELECT chiller,
           AVG(CASE WHEN period = 'before' THEN kw_per_rt END) AS before_kw_per_rt,
           AVG(CASE WHEN period = 'after'  THEN kw_per_rt END) AS after_kw_per_rt
    FROM windowed
    GROUP BY chiller
)
SELECT chiller,
       ROUND(before_kw_per_rt, 4) AS before_kw_per_rt,
       ROUND(after_kw_per_rt, 4)  AS after_kw_per_rt,
       ROUND((before_kw_per_rt - after_kw_per_rt) / before_kw_per_rt * 100, 1) AS improvement_pct
FROM summary
ORDER BY chiller;

-- name: 05_plant_savings
-- Energy saved = efficiency gain (kW/RT) x average load (RT) x hours in a month.
WITH windowed AS (
    SELECT chiller, cooling_load_rt, kw_per_rt,
           CASE WHEN date < '2024-08-28' THEN 'before' ELSE 'after' END AS period
    FROM clean
    WHERE date >= date('2024-08-28', '-60 days')
      AND date <  date('2024-08-28', '+60 days')
),
per_chiller AS (
    SELECT chiller,
           AVG(CASE WHEN period = 'before' THEN kw_per_rt END) AS before_kw_per_rt,
           AVG(CASE WHEN period = 'after'  THEN kw_per_rt END) AS after_kw_per_rt,
           AVG(cooling_load_rt)                                AS avg_load_rt
    FROM windowed
    GROUP BY chiller
)
SELECT ROUND(AVG((before_kw_per_rt - after_kw_per_rt) / before_kw_per_rt) * 100, 1) AS plant_improvement_pct,
       ROUND(SUM((before_kw_per_rt - after_kw_per_rt) * avg_load_rt * 24 * 30), 0)  AS kwh_saved_per_month,
       ROUND(SUM((before_kw_per_rt - after_kw_per_rt) * avg_load_rt * 24 * 30) * 0.30, 0) AS sgd_saved_per_month
FROM per_chiller;