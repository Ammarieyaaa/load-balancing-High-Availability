
#!/bin/bash

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

SCENARIO="${1:-fast}"
ROUNDS=3
THREADS=2
CONNECTIONS=30
DURATION=20
WARMUP=5

case "$SCENARIO" in
    fast)
        URL="http://localhost:8080/"
        ;;
    slow)
        URL="http://localhost:8080/slow.bin"
        ;;
    *)
        echo "Usage: $0 {fast|slow}"
        exit 1
        ;;
esac

mkdir -p results

CSV="results/benchmark_${SCENARIO}.csv"

if ! command -v wrk >/dev/null 2>&1; then
    echo "Erreur : wrk n'est pas installé."
    exit 1
fi

if ! docker ps --format '{{.Names}}' | grep -qx haproxy; then
    echo "Erreur : le conteneur haproxy n'est pas actif."
    exit 1
fi

echo "scenario,strategy,round,requests,requests_per_sec,latency_avg,latency_max" > "$CSV"

STRATEGIES=(roundrobin leastconn source weighted)

for strategy in "${STRATEGIES[@]}"; do
    echo
    echo "======================================"
    echo "Strategie : $strategy"
    echo "Scenario : $SCENARIO"
    echo "======================================"

    ./set_strategy.sh "$strategy"

    echo "Attente de la stabilisation..."
    sleep 5

    echo "Echauffement : ${WARMUP}s"
    wrk -t"$THREADS" -c"$CONNECTIONS" -d"${WARMUP}s" "$URL" >/dev/null

    for round in $(seq 1 "$ROUNDS"); do
        echo
        echo "Mesure $round/$ROUNDS : $strategy"

        LOG="results/tmp_${SCENARIO}_${strategy}_${round}.txt"

        wrk -t"$THREADS" -c"$CONNECTIONS" -d"${DURATION}s" "$URL" | tee "$LOG"

        REQUESTS=$(awk '/requests in/ {print $1}' "$LOG")
        RPS=$(awk '/Requests\/sec:/ {print $2}' "$LOG")
        AVG=$(awk '/Latency/ && /ms/ {print $2}' "$LOG")
        MAX=$(awk '/Latency/ && /ms/ {print $4}' "$LOG")

        echo "$SCENARIO,$strategy,$round,$REQUESTS,$RPS,$AVG,$MAX" >> "$CSV"

        sleep 3
    done
done

echo
echo "Benchmark termine."
echo "Resultats enregistres dans : $CSV"
cat "$CSV"
chmod +x scripts/benchmark.sh
