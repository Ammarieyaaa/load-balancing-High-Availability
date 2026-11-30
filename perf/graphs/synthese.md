# Synthese V0 vs V1 (moyenne ± ecart-type sur 3 essais)

## C1 et C2

| Scenario | Version | Debit (req/s) | Latence moy. (ms) | p95 (ms) | Erreurs (%) |
|---|---|---|---|---|---|
| C1 | V0 | 4 557 ± 129 | 20.9 ± 0.2 | 77.6 ± 0.6 | 0.006 ± 0.002 |
| C1 | V1 | 13 003 ± 1 780 | 3.0 ± 0.0 | 18.6 ± 0.2 | 0.003 ± 0.000 |
| C2 | V0 | 5 386 ± 191 | 57.0 ± 2.1 | 101.4 ± 0.5 | 0.186 ± 0.006 |
| C2 | V1 | 17 297 ± 1 019 | 20.9 ± 0.6 | 59.3 ± 0.1 | 0.046 ± 0.024 |

## C3 (montee progressive)

| Connexions | Debit V0 | Debit V1 | Rapport | p95 V0 (ms) | p95 V1 (ms) |
|---|---|---|---|---|---|
| 5 | 3 608 ± 62 | 11 411 ± 251 | 3.16x | 70.8 ± 0.3 | 0.6 ± 0.0 |
| 10 | 4 410 ± 114 | 13 960 ± 713 | 3.17x | 76.6 ± 0.3 | 16.0 ± 1.4 |
| 25 | 5 314 ± 153 | 15 442 ± 146 | 2.91x | 82.7 ± 0.4 | 28.1 ± 4.0 |
| 50 | 5 514 ± 187 | 16 117 ± 49 | 2.92x | 86.9 ± 0.6 | 29.3 ± 0.9 |
| 100 | 5 627 ± 278 | 16 547 ± 339 | 2.94x | 94.1 ± 0.1 | 36.8 ± 0.3 |
| 200 | 5 583 ± 56 | 16 962 ± 767 | 3.04x | 98.4 ± 0.2 | 48.6 ± 0.9 |
| 400 | 5 508 ± 154 | 15 367 ± 633 | 2.79x | 126.8 ± 1.1 | 71.3 ± 0.7 |
| 800 | 5 497 ± 284 | 13 545 ± 471 | 2.46x | 261.8 ± 50.9 | 103.8 ± 2.7 |

## Indicateurs cles

- V0 : pic de 5 627 req/s a 100 connexions ; 95% du pic deja atteint a 50 connexions ; debit a 800 connexions : 5 497 req/s (-2% par rapport au pic)
- V1 : pic de 16 962 req/s a 200 connexions ; 95% du pic deja atteint a 50 connexions ; debit a 800 connexions : 13 545 req/s (-20% par rapport au pic)
- Debit maximal avec p95 <= 100 ms : V0 5 627 req/s (a 100 conn.) ; V1 16 962 req/s (a 200 conn.) ; rapport x3.01
- C1 : debit V1 / V0 = x2.85
- C2 : debit V1 / V0 = x3.21
- Erreurs cumulees V0 : 2 715 sur 3 768 600 requetes (0.072 %)
- Erreurs cumulees V1 : 3 779 sur 11 058 244 requetes (0.034 %)
