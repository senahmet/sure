import { Controller } from "@hotwired/stimulus";
import * as d3 from "d3";
import {
  CHART_TOOLTIP_CONTEXT_CLASSES,
  CHART_TOOLTIP_VALUE_CLASSES,
  createChartTooltip,
} from "utils/chart_tooltip";

// Projected goal balance for a baseline and one or more scenarios. Renders a
// line per series (the baseline dashed), a dashed goal line, a marker where
// each line reaches the goal, and a hover scrubber with every series' value.
//
// `compact` draws the same lines without axes, labels or hover, for the
// sparklines on scenario cards.
//
// Data shape (ScenariosHelper#projection_chart_data):
//   { series: [{ id, name, color, values: [number], reach, dashed }],
//     target, x_max, start: "YYYY-MM-DD", currency, goal_label }
export default class extends Controller {
  static values = {
    data: Object,
    compact: { type: Boolean, default: false },
    showArea: { type: Boolean, default: true },
  };

  connect() {
    this._uid = Math.random().toString(36).slice(2, 8);
    if (typeof ResizeObserver !== "undefined") {
      this._observer = new ResizeObserver(() => this._draw());
      this._observer.observe(this.element);
    } else {
      this._draw();
    }
    this._themeObserver = new MutationObserver(() => this._draw());
    this._themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme"],
    });
  }

  disconnect() {
    this._observer?.disconnect();
    this._themeObserver?.disconnect();
    this._clear();
  }

  dataValueChanged() {
    if (this._uid) this._draw();
  }

  _clear() {
    d3.select(this.element).selectAll("*").remove();
    this._tooltip = null;
  }

  _palette() {
    const isDark =
      document.documentElement.getAttribute("data-theme") === "dark";
    return {
      textPrimary: isDark ? "#ffffff" : "#171717",
      textSecondary: isDark ? "#cfcfcf" : "#737373",
      textSubdued: "#9e9e9e",
      grid: isDark ? "rgba(255,255,255,0.10)" : "rgba(0,0,0,0.06)",
      baseline: "#9e9e9e",
      container: "var(--color-container)",
    };
  }

  _draw() {
    this._clear();
    const data = this.dataValue || {};
    const series = data.series || [];
    const width = this.element.clientWidth;
    const height = this.element.clientHeight;
    if (!series.length || width <= 0 || height <= 0) return;

    const compact = this.compactValue;
    const colors = this._palette();
    const colorOf = (s) => (s.color === "baseline" ? colors.baseline : s.color);
    const xMax = Math.max(6, data.x_max || 60);
    const target = Number(data.target) || 0;

    const margin = compact
      ? { top: 6, right: 4, bottom: 6, left: 4 }
      : { top: 28, right: 24, bottom: 30, left: width < 480 ? 52 : 64 };
    const innerWidth = width - margin.left - margin.right;
    const innerHeight = height - margin.top - margin.bottom;

    let yMax = target * 1.12;
    series.forEach((s) => {
      s.values.slice(0, xMax + 1).forEach((v) => {
        yMax = Math.max(yMax, v);
      });
    });
    const y = d3
      .scaleLinear()
      .domain([0, yMax * 1.04 || 1])
      .nice(4)
      .range([innerHeight, 0])
      .clamp(true);
    const x = d3.scaleLinear().domain([0, xMax]).range([0, innerWidth]);

    const svg = d3
      .select(this.element)
      .append("svg")
      .attr("width", width)
      .attr("height", height)
      .attr("role", compact ? null : "img")
      .attr("aria-hidden", compact ? "true" : null)
      .attr(
        "aria-label",
        compact ? null : this.element.dataset.ariaLabel || null,
      )
      .style("display", "block")
      .style("overflow", "visible");
    const g = svg
      .append("g")
      .attr("transform", `translate(${margin.left},${margin.top})`);

    if (!compact) {
      const ticks = y.ticks(4);
      g.selectAll("line.grid")
        .data(ticks)
        .join("line")
        .attr("x1", 0)
        .attr("x2", innerWidth)
        .attr("y1", (t) => y(t))
        .attr("y2", (t) => y(t))
        .attr("stroke", colors.grid);
      g.selectAll("text.y")
        .data(ticks)
        .join("text")
        .attr("x", -10)
        .attr("y", (t) => y(t))
        .attr("dy", "0.32em")
        .attr("text-anchor", "end")
        .attr("font-size", 11)
        .attr("fill", colors.textSubdued)
        .attr("class", "tabular-nums privacy-sensitive")
        .text((t) => this._compactMoney(t, data.currency));

      // The smallest month step that leaves each "Mon YYYY" label room on
      // this chart's width, so labels never overlap on narrow screens.
      const minLabelGap = 90;
      const step =
        [6, 12, 24, 36, 60, 120].find(
          (months) => (months / xMax) * innerWidth >= minLabelGap,
        ) ?? xMax;
      const xTicks = d3.range(0, xMax + 1, step);
      g.selectAll("text.x")
        .data(xTicks)
        .join("text")
        .attr("x", (m) => x(m))
        .attr("y", innerHeight + 20)
        .attr("text-anchor", (m) =>
          m === 0 ? "start" : x(m) > innerWidth - 30 ? "end" : "middle",
        )
        .attr("font-size", 12)
        .attr("fill", colors.textSecondary)
        .text((m) => this._monthLabel(data.start, m));
    }

    // Goal line.
    g.append("line")
      .attr("x1", 0)
      .attr("x2", innerWidth)
      .attr("y1", y(target))
      .attr("y2", y(target))
      .attr("stroke", colors.textSecondary)
      .attr("stroke-width", 1)
      .attr("stroke-dasharray", "3 3")
      .attr("opacity", compact ? 0.6 : 1);
    if (!compact) {
      g.append("text")
        .attr("x", innerWidth)
        .attr("y", y(target) - 8)
        .attr("text-anchor", "end")
        .attr("font-size", 12)
        .attr("font-weight", 500)
        .attr("fill", colors.textPrimary)
        .attr("paint-order", "stroke")
        .attr("stroke", colors.container)
        .attr("stroke-width", 4)
        .attr("class", "privacy-sensitive")
        .text(
          `${data.goal_label} · ${this._compactMoney(target, data.currency)}`,
        );
    }

    const visible = (s) => s.values.slice(0, xMax + 1);
    const line = d3
      .line()
      .x((_, i) => x(i))
      .y((v) => y(v));

    if (!compact && this.showAreaValue) {
      const defs = svg.append("defs");
      series
        .filter((s) => !s.dashed)
        .forEach((s) => {
          const id = `scenario-area-${this._uid}-${s.id}`;
          const gradient = defs
            .append("linearGradient")
            .attr("id", id)
            .attr("x1", 0)
            .attr("x2", 0)
            .attr("y1", 0)
            .attr("y2", 1);
          gradient
            .append("stop")
            .attr("offset", "0%")
            .attr("stop-color", colorOf(s))
            .attr("stop-opacity", 0.22);
          gradient
            .append("stop")
            .attr("offset", "100%")
            .attr("stop-color", colorOf(s))
            .attr("stop-opacity", 0);
          const area = d3
            .area()
            .x((_, i) => x(i))
            .y0(innerHeight)
            .y1((v) => y(v));
          g.append("path")
            .attr("d", area(visible(s)))
            .attr("fill", `url(#${id})`);
        });
    }

    series.forEach((s) => {
      g.append("path")
        .attr("d", line(visible(s)))
        .attr("fill", "none")
        .attr("stroke", colorOf(s))
        .attr("stroke-width", s.dashed ? 1.5 : 2)
        .attr("stroke-dasharray", s.dashed ? "4 4" : null)
        .attr("stroke-linejoin", "round")
        .attr("stroke-linecap", "round");
    });

    if (compact) return;

    // Reach markers, labels staggered so neighbours don't collide.
    series
      .filter(
        (s) => s.reach !== null && s.reach !== undefined && s.reach <= xMax,
      )
      .forEach((s, i) => {
        const mx = x(s.reach);
        g.append("line")
          .attr("x1", mx)
          .attr("x2", mx)
          .attr("y1", y(target))
          .attr("y2", innerHeight)
          .attr("stroke", colorOf(s))
          .attr("stroke-dasharray", "2 2")
          .attr("opacity", 0.7);
        g.append("circle")
          .attr("cx", mx)
          .attr("cy", y(target))
          .attr("r", 5)
          .attr("fill", colorOf(s))
          .attr("stroke", colors.container)
          .attr("stroke-width", 2);
        g.append("text")
          .attr("x", mx)
          .attr("y", y(target) + (i % 2 ? 32 : 18))
          .attr("text-anchor", "middle")
          .attr("font-size", 11)
          .attr("font-weight", 500)
          .attr("fill", colorOf(s))
          .attr("paint-order", "stroke")
          .attr("stroke", colors.container)
          .attr("stroke-width", 4)
          .text(this._monthLabel(data.start, s.reach));
      });

    this._installHover(g, {
      x,
      y,
      xMax,
      margin,
      innerWidth,
      innerHeight,
      series,
      colorOf,
      colors,
      data,
      target,
    });
  }

  _installHover(
    g,
    {
      x,
      y,
      xMax,
      margin,
      innerWidth,
      innerHeight,
      series,
      colorOf,
      colors,
      data,
      target,
    },
  ) {
    this.element.style.position = "relative";
    this._tooltip = createChartTooltip(this.element);
    const scrubber = g.append("g").style("display", "none");
    scrubber
      .append("line")
      .attr("y1", 0)
      .attr("y2", innerHeight)
      .attr("stroke", colors.textSubdued)
      .attr("stroke-width", 1);
    const dots = series.map((s) =>
      scrubber
        .append("circle")
        .attr("r", 4)
        .attr("fill", colorOf(s))
        .attr("stroke", colors.container)
        .attr("stroke-width", 2),
    );

    g.append("rect")
      .attr("width", innerWidth)
      .attr("height", innerHeight)
      .attr("fill", "transparent")
      .style("cursor", "crosshair")
      .on("mousemove", (event) => {
        const [px] = d3.pointer(event);
        const month = Math.round(Math.max(0, Math.min(xMax, x.invert(px))));
        const hx = x(month);
        scrubber.style("display", null);
        scrubber.select("line").attr("x1", hx).attr("x2", hx);
        // A line ends at the month it reaches the goal.
        const hasValue = (s) => s.values[month] !== undefined;
        series.forEach((s, i) => {
          dots[i]
            .style("display", hasValue(s) ? null : "none")
            .attr("cx", hx)
            .attr("cy", y(s.values[month] ?? 0));
        });

        const rows = series
          .filter(hasValue)
          .map(
            (s) =>
              `<div class="flex items-center gap-2"><span class="inline-block w-2 h-2 rounded-full" style="background-color:${colorOf(s)}"></span><span class="text-secondary flex-1 whitespace-nowrap">${this._escape(s.name)}</span><span class="${CHART_TOOLTIP_VALUE_CLASSES}">${this._money(s.values[month], data.currency)}</span></div>`,
          )
          .join("");
        this._tooltip.innerHTML = `<div class="${CHART_TOOLTIP_CONTEXT_CLASSES}">${this._monthLabel(data.start, month)}</div><div class="flex flex-col gap-1 min-w-44">${rows}<div class="flex items-center gap-2"><span class="inline-block w-2 h-2 rounded-full" style="background-color:${colors.textSecondary}"></span><span class="text-secondary flex-1">${this._escape(data.goal_label)}</span><span class="${CHART_TOOLTIP_VALUE_CLASSES}">${this._money(target, data.currency)}</span></div></div>`;
        this._tooltip.style.display = "block";
        const flip = hx > innerWidth * 0.6;
        this._tooltip.style.top = "8px";
        this._tooltip.style.left = `${margin.left + hx + (flip ? -12 : 12)}px`;
        this._tooltip.style.transform = flip ? "translateX(-100%)" : "none";
      })
      .on("mouseleave", () => {
        scrubber.style("display", "none");
        if (this._tooltip) this._tooltip.style.display = "none";
      });
  }

  _monthLabel(start, offset) {
    const [year, month] = (start || "").split("-").map(Number);
    const date = new Date(Date.UTC(year, month - 1 + offset, 1));
    return date.toLocaleDateString(undefined, {
      month: "short",
      year: "numeric",
      timeZone: "UTC",
    });
  }

  _money(value, currency) {
    try {
      return new Intl.NumberFormat(undefined, {
        style: "currency",
        currency,
        maximumFractionDigits: 0,
      }).format(value);
    } catch {
      return Math.round(value).toLocaleString();
    }
  }

  _compactMoney(value, currency) {
    try {
      return new Intl.NumberFormat(undefined, {
        style: "currency",
        currency,
        notation: "compact",
        maximumFractionDigits: 1,
      }).format(value);
    } catch {
      return Math.round(value).toLocaleString();
    }
  }

  _escape(text) {
    const div = document.createElement("div");
    div.textContent = text ?? "";
    return div.innerHTML;
  }
}
