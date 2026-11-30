#!/usr/bin/env python3
"""Bloc E : lit perf/results/C*_v*_*.csv, calcule moyennes et ecarts-types
(3 repetitions) et trace les graphiques V0 vs V1.

Usage (depuis la racine du depot) :  python3 perf/plot.py
Sorties : perf/graphs/*.png, synthese.csv, synthese.md
"""
import glob
import os
import re
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd

DIR = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(DIR, "results")
OUT = os.path.join(DIR, "graphs")
os.makedirs(OUT, exist_ok=True)

SEUIL_P95 = 100.0   # ms : temps de reponse juge acceptable (pour BNF3)
SEUIL_SAT = 0.95    # saturation = 1er palier atteignant 95 % du debit max
COUL = {"v0": "#d1495b", "v1": "#2e86ab"}
NOM = {"v0": "V0 (1 serveur)", "v1": "V1 (HAProxy + 3 serveurs)"}
LIBELLE = {"C1": "C1 : charge normale\n(10 connexions)",
           "C2": "C2 : pic de charge\n(300 connexions)"}

# ---------------------------------------------------------------- chargement
parts = []
for f in sorted(glob.glob(os.path.join(RES, "C[123]_v[01]_*.csv"))):
    m = re.match(r"(C[123])_(v[01])_(\d+)\.csv$", os.path.basename(f))
    if not m:
        continue
    d = pd.read_csv(f)
    if d.empty:
        print(f"ATTENTION : {os.path.basename(f)} est vide, ignore")
        continue
    d["scenario"], d["version"], d["run"] = m.group(1), m.group(2), int(m.group(3))
    parts.append(d)
if not parts:
    sys.exit("Aucun CSV trouve dans " + RES)

df = pd.concat(parts, ignore_index=True)
df["taux_err"] = 100.0 * df["erreurs"] / df["requetes"]

METR = ["rps", "latence", "p95", "taux_err", "requetes", "erreurs"]
cle = ["scenario", "version", "connexions"]
g = df.groupby(cle)
mean = g[METR].mean()
std = g[METR].std().fillna(0.0)          # ecart-type d'echantillon (n-1)
nruns = g["run"].nunique()

for (s, v), n in df.groupby(["scenario", "version"])["run"].nunique().items():
    if n < 3:
        print(f"ATTENTION : {s} {v} n'a que {n} repetition(s)")


def val(s, v, metr):
    """C1 et C2 n'ont qu'un palier : renvoie (moyenne, ecart-type)."""
    return mean.loc[(s, v)][metr].iloc[0], std.loc[(s, v)][metr].iloc[0]


def sauver(fig, nom):
    fig.tight_layout()
    fig.savefig(os.path.join(OUT, nom), dpi=150)
    plt.close(fig)
    print("  ->", nom)


def n(x, dec=0):
    """Nombre avec espace comme separateur de milliers."""
    return f"{x:,.{dec}f}".replace(",", " ")


# ------------------------------------------------- barres C1 / C2 (V0 vs V1)
def barres(ax, metr, ylabel, titre, dec=0):
    x = np.arange(2)
    w = 0.36
    for k, v in enumerate(["v0", "v1"]):
        mm = [val(s, v, metr)[0] for s in ("C1", "C2")]
        ss = [val(s, v, metr)[1] for s in ("C1", "C2")]
        b = ax.bar(x + (k - 0.5) * w, mm, w, yerr=ss, capsize=5,
                   color=COUL[v], label=NOM[v])
        for r, a in zip(b, mm):
            ax.text(r.get_x() + r.get_width() / 2, r.get_height(),
                    n(a, dec), ha="center", va="bottom", fontsize=9)
    ax.set_xticks(x)
    ax.set_xticklabels([LIBELLE["C1"], LIBELLE["C2"]])
    ax.set_ylabel(ylabel)
    ax.set_title(titre)
    ax.grid(axis="y", alpha=0.3)


print("Graphiques :")
fig, ax = plt.subplots(figsize=(7, 4.5))
barres(ax, "rps", "requetes par seconde", "Debit (moyenne et ecart-type, 3 essais)")
ax.legend()
sauver(fig, "debit_C1_C2.png")

fig, axs = plt.subplots(1, 2, figsize=(11, 4.5))
barres(axs[0], "latence", "ms", "Latence moyenne", 1)
barres(axs[1], "p95", "ms", "Latence p95", 1)
axs[0].legend()
sauver(fig, "latence_C1_C2.png")

fig, axs = plt.subplots(1, 2, figsize=(11, 4.5))
barres(axs[0], "erreurs", "erreurs", "Nombre d'erreurs (timeouts wrk)", 0)
barres(axs[1], "taux_err", "% des requetes", "Taux d'erreur", 3)
axs[0].legend()
sauver(fig, "erreurs_C1_C2.png")

# ------------------------------------------------------------ C3 : montee
c3 = {v: mean.loc[("C3", v)].sort_index() for v in ("v0", "v1")}
c3s = {v: std.loc[("C3", v)].sort_index() for v in ("v0", "v1")}


def saturation(v):
    m = c3[v]["rps"]
    pic = m.max()
    return int(m[m >= SEUIL_SAT * pic].index.min()), pic


def debit_sous_seuil(v):
    t = c3[v]
    ok = t[t["p95"] <= SEUIL_P95]
    if ok.empty:
        return None
    i = ok["rps"].idxmax()
    return int(i), ok.loc[i, "rps"], ok.loc[i, "p95"]


def courbe(ax, metr, ylabel):
    for v in ("v0", "v1"):
        ax.errorbar(c3[v].index, c3[v][metr], yerr=c3s[v][metr], marker="o",
                    capsize=3, color=COUL[v], label=NOM[v])
    ax.set_xscale("log")
    ax.set_xticks(list(c3["v0"].index))
    ax.set_xticklabels([str(int(c)) for c in c3["v0"].index])
    ax.set_xlabel("connexions simultanees")
    ax.set_ylabel(ylabel)
    ax.grid(alpha=0.3)


fig, ax = plt.subplots(figsize=(8, 4.8))
courbe(ax, "rps", "requetes par seconde")
for v in ("v0", "v1"):
    pic_c = int(c3[v]["rps"].idxmax())
    pic = c3[v]["rps"].max()
    ax.plot([pic_c], [pic], marker="*", markersize=16, color=COUL[v], zorder=5)
    ax.annotate(f"pic {v.upper()} : {n(pic)} req/s\na {pic_c} connexions",
                (pic_c, pic), textcoords="offset points",
                xytext=(10, -42) if v == "v0" else (-150, 18),
                fontsize=9, color=COUL[v])
ax.set_ylim(0, c3["v1"]["rps"].max() * 1.22)
ax.set_title("C3 : montee progressive, debit")
ax.legend(loc="center right")
sauver(fig, "C3_debit.png")

fig, ax = plt.subplots(figsize=(8, 4.8))
courbe(ax, "p95", "p95 (ms)")
ax.axhline(SEUIL_P95, color="gray", ls=":")
ax.text(5.1, SEUIL_P95 * 1.03, f"seuil {SEUIL_P95:.0f} ms", color="gray", fontsize=9)
ax.set_title("C3 : montee progressive, latence p95")
ax.legend()
sauver(fig, "C3_latence_p95.png")

fig, ax = plt.subplots(figsize=(8, 4.8))
for v in ("v0", "v1"):
    ax.plot(c3[v]["p95"], c3[v]["rps"], marker="o", color=COUL[v], label=NOM[v])
ax.axvline(SEUIL_P95, color="gray", ls=":")
ax.set_xlabel("p95 (ms)")
ax.set_ylabel("requetes par seconde")
ax.set_title(f"Debit en fonction du temps de reponse (seuil p95 = {SEUIL_P95:.0f} ms)")
ax.grid(alpha=0.3)
ax.legend()
sauver(fig, "C3_debit_vs_p95.png")

# ---------------------------------------------------------------- synthese
lignes = []
for (s, v, c), mm in mean.iterrows():
    ss = std.loc[(s, v, c)]
    lignes.append({
        "scenario": s, "version": v, "connexions": c, "essais": nruns.loc[(s, v, c)],
        "rps_moy": round(mm["rps"], 1), "rps_std": round(ss["rps"], 1),
        "latence_moy_ms": round(mm["latence"], 2), "latence_std": round(ss["latence"], 2),
        "p95_moy_ms": round(mm["p95"], 2), "p95_std": round(ss["p95"], 2),
        "erreurs_moy_pct": round(mm["taux_err"], 3), "erreurs_std_pct": round(ss["taux_err"], 3),
    })
tab = pd.DataFrame(lignes)
tab.to_csv(os.path.join(OUT, "synthese.csv"), index=False)


def pm(m, s, dec=0):
    return f"{m:,.{dec}f} ± {s:,.{dec}f}".replace(",", " ")


md = ["# Synthese V0 vs V1 (moyenne ± ecart-type sur 3 essais)\n"]
md.append("## C1 et C2\n")
md.append("| Scenario | Version | Debit (req/s) | Latence moy. (ms) | p95 (ms) | Erreurs (%) |")
md.append("|---|---|---|---|---|---|")
for s in ("C1", "C2"):
    for v in ("v0", "v1"):
        md.append(f"| {s} | {v.upper()} | {pm(*val(s, v, 'rps'))} | "
                  f"{pm(*val(s, v, 'latence'), 1)} | {pm(*val(s, v, 'p95'), 1)} | "
                  f"{pm(*val(s, v, 'taux_err'), 3)} |")
md.append("\n## C3 (montee progressive)\n")
md.append("| Connexions | Debit V0 | Debit V1 | Rapport | p95 V0 (ms) | p95 V1 (ms) |")
md.append("|---|---|---|---|---|---|")
for c in c3["v0"].index:
    a, b = c3["v0"].loc[c], c3["v1"].loc[c]
    sa, sb = c3s["v0"].loc[c], c3s["v1"].loc[c]
    md.append(f"| {int(c)} | {pm(a['rps'], sa['rps'])} | {pm(b['rps'], sb['rps'])} | "
              f"{b['rps'] / a['rps']:.2f}x | {pm(a['p95'], sa['p95'], 1)} | "
              f"{pm(b['p95'], sb['p95'], 1)} |")
md.append("\n## Indicateurs cles\n")
for v in ("v0", "v1"):
    sat, pic = saturation(v)
    pic_c = int(c3[v]["rps"].idxmax())
    md.append(f"- {v.upper()} : pic de {n(pic)} req/s a {pic_c} connexions ; "
              f"{SEUIL_SAT:.0%} du pic deja atteint a {sat} connexions ; "
              f"debit a 800 connexions : {n(c3[v]['rps'].iloc[-1])} req/s "
              f"({c3[v]['rps'].iloc[-1] / pic - 1:+.0%} par rapport au pic)")
r0, r1 = debit_sous_seuil("v0"), debit_sous_seuil("v1")
if r0 and r1:
    md.append(f"- Debit maximal avec p95 <= {SEUIL_P95:.0f} ms : "
              f"V0 {n(r0[1])} req/s (a {r0[0]} conn.) ; V1 {n(r1[1])} req/s "
              f"(a {r1[0]} conn.) ; rapport x{r1[1] / r0[1]:.2f}")
for s_ in ("C1", "C2"):
    md.append(f"- {s_} : debit V1 / V0 = x{val(s_, 'v1', 'rps')[0] / val(s_, 'v0', 'rps')[0]:.2f}")
tot = df.groupby("version")[["erreurs", "requetes"]].sum()
for v in ("v0", "v1"):
    e, r = tot.loc[v]
    md.append(f"- Erreurs cumulees {v.upper()} : {n(e)} sur {n(r)} requetes ({100 * e / r:.3f} %)")
with open(os.path.join(OUT, "synthese.md"), "w", encoding="utf-8") as fh:
    fh.write("\n".join(md) + "\n")

print("\n" + "\n".join(md))
print("\nFichiers ecrits dans", OUT)