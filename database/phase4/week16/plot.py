"""从指定导出目录生成四幅图。"""
import sys
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd
import numpy as np

src, out = map(Path, sys.argv[1:])
out.mkdir(exist_ok=True, parents=True)
plt.rcParams.update({"font.sans-serif": ["Microsoft YaHei", "SimHei", "DejaVu Sans"],
                     "axes.spines.top": False, "axes.spines.right": False,
                     "axes.spines.left": False, "axes.edgecolor": "#ccd5df",
                     "axes.titleweight": "bold", "axes.titlelocation": "left",
                     "axes.titlepad": 12, "axes.grid": True, "axes.grid.axis": "y",
                     "grid.color": "#e7edf0", "axes.axisbelow": True,
                     "text.color": "#17334b", "legend.frameon": False})
colors = ["#166e80", "#d96538", "#5459a3", "#508137"]


def load(name):
    return pd.read_csv(src / (name + ".csv"))


def save(name, title):
    plt.gcf().suptitle(title, fontsize=16, weight="bold", x=.03, ha="left")
    plt.tight_layout(pad=1.6)
    plt.savefig(out / (name+".png"), dpi=160)
    plt.close()


history = load("history")
best = load("prediction_run").model_name.iloc[0].split("-")[-1]
test = load("backtest")
for mode in ["history", "test"]:
    fig, axes = plt.subplots(2, 2, figsize=(11, 6))
    for ax, (pid, g) in zip(axes.flat, history.groupby("product_id")):
        ax.set_title(g.product_name.iloc[0])
        if mode == "history":
            ax.plot(g.day_index, g.sales_qty, color=colors[0], lw=1.6)
            ax.axvspan(72.5, 90, color="#fceadd")
            ax.set_xticks([1, 34, 64, 73, 90], ["9/28","10/31","11/30","12/9","12/26"])
        else:
            t = test[(test.model==best)&(test.product_id==pid)]
            x = np.arange(9,27)
            ax.plot(x, t.actual, "o-", ms=4, color=colors[0], label="实际")
            ax.plot(x, t.predicted, "--", color=colors[1], label=best+" 预测")
            ax.set_xticks([9,12,16,20,23,26])
            ax.legend(ncol=2, loc="upper right", fontsize=9)
        ax.set_ylim(0, ax.get_ylim()[1]*1.25)
    save(mode, "90 天销量（杯）  /  浅橙色为测试期" if mode=="history" else "12 月逐日回测（杯）  /  9 日至 26 日")

s = load("metrics").query("stage=='test'").groupby("model")[["mae","rmse"]].mean()
fig, axes = plt.subplots(1,2,figsize=(9,4))
for ax, tag in zip(axes,s.columns):
    ax.set_title(tag.upper())
    ax.bar_label(ax.bar(s.index,s[tag], color=["#8498aa",*colors[:2]],width=.55),fmt="%.2f",padding=5)
    ax.set_ylim(0,12)
save("metrics","测试误差（杯）  /  四款饮品等权平均")

s = load("restock_suggestion").merge(load("inputs").drop_duplicates("ingredient_id"),on="ingredient_id")
fig, axes = plt.subplots(1,2,figsize=(12,5))
for ax,(unit,g) in zip(axes,s.groupby("unit")):
    ax.set_title("单位 "+unit)
    x = np.arange(len(g))
    for j,(tag,name) in enumerate(zip(["current_stock","predicted_usage","safety_stock","suggested_qty"],
                                      ["现存","需求","安全库存","建议补货"])):
        ax.bar(x+(j-1.5)*.19,g[tag],.18,label=name,color=colors[j])
    ax.set_xticks(x,g.ingredient_name)
    ax.legend(ncol=2,fontsize=9)
    ax.set_ylim(0,g.current_stock.max()*1.4)
save("inventory","12 月 27 日备料  /  九种原料均无需补货")
