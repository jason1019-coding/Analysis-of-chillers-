# Chiller Efficiency Monitoring: Detecting Degradation and Quantifying Savings

A data analytics project on finding a hidden efficiency problem in an industrial cooling plant and measuring the impact of fixing it.

> **Data note:** the dataset is **simulated** (`generate_data.py`). It models a 4-chiller plant with gradual scaling and a filtration intervention. It is not real plant data, and the results below come from that simulation. The value of this project is the method, which applies unchanged to real meter data.

## Business question
Chillers can lose efficiency slowly through scaling and fouling, so power creeps up without any single alarm. Can we:
1. detect the degradation early,
2. identify which units are worst affected and why,
3. quantify the energy and cost impact of the fix?

## Approach
| Step | What I did | Tools |
|---|---|---|
| Clean | Interpolated short gaps in missing power readings; flagged operational spikes using a rolling median/MAD rule | pandas |
| Engineer a metric | Converted raw power into **kW per refrigeration ton (kW/RT)**, so efficiency is comparable across different cooling loads | pandas |
| Detect | 14-day rolling kW/RT per chiller vs a healthy baseline; alert when more than 3% worse | pandas |
| Root cause | Tested whether water turbidity and outlet temperature track efficiency loss | correlation |
| Measure impact | Compared 60 days before vs after filtration per chiller using a SQL query, then converted to kWh and S$ | SQL (SQLite), pandas |
| Communicate | Three charts that tell the story | matplotlib |

## Key findings (simulated data)
- **Degradation was gradual and uneven.** Efficiency drifted 2.9% to 5.5% worse than baseline across the four chillers before the fix; CH-3 was worst.
- **A fixed 3% alert rule has a blind spot.** It flagged CH-3 first (June), then CH-2 and CH-4 (August), and **never flagged CH-1**, which peaked at 2.9%. A per-unit or trend-based rule would catch it.
- **Water quality is the leading indicator.** Turbidity correlated strongly with efficiency loss (r = 0.88), and outlet temperature drift also tracked it (r = 0.75). This points to scaling and fouling, not load.
- **Filtration improved efficiency by 7.8% to 10.0% per chiller (8.9% plant-wide).**
- **Estimated saving: about 24,000 kWh per month, roughly S$7,200 per month** at an assumed S$0.30/kWh tariff.

![Efficiency trend](chart_1_efficiency_trend.png)
![Turbidity vs efficiency](chart_2_turbidity_vs_efficiency.png)
![Before vs after](chart_3_before_after.png)

## Limitations
- Simulated data: the patterns were built in, so this demonstrates the analysis method, not a discovery.
- The tariff (S$0.30/kWh) is an assumption.
- A before/after comparison does not rule out other changes happening at the same time (e.g. weather). Normalising by load helps, but a real study would also control for outdoor temperature.
- Correlation between turbidity and efficiency loss supports, but does not prove, the scaling explanation.

## Run it
```bash
pip install pandas numpy matplotlib
python generate_data.py    # creates chiller_data.csv
python analysis.py         # prints results and saves the charts
```

## Possible extensions
- Add outdoor temperature as a control variable
- Replace the fixed alert threshold with a statistical control chart (CUSUM)
- Build a Streamlit dashboard on top of the analysis
