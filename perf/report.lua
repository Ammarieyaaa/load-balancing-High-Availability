-- Appelé par wrk à la fin du test : affiche une ligne RESULT
-- requetes, erreurs, latence moyenne (ms), p95 (ms), débit (req/s)
done = function(summary, latency, requests)
  local e = summary.errors
  local errs = e.connect + e.read + e.write + e.status + e.timeout
  local rps = summary.requests / (summary.duration / 1000000)
  io.write(string.format("RESULT,%d,%d,%.3f,%.3f,%.1f\n",
    summary.requests, errs, latency.mean / 1000,
    latency:percentile(95) / 1000, rps))
end
