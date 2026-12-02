import { Controller } from "@hotwired/stimulus";

// Select mode on the scenarios grid: picking two or more cards enables the
// Compare and Merge submit buttons. In browse mode a card is a plain link.
export default class extends Controller {
  static targets = ["browse", "select", "checkbox", "count", "action"];
  static values = {
    selecting: { type: Boolean, default: false },
    noneLabel: String,
    countLabel: String,
  };

  start() {
    this.selectingValue = true;
  }

  stop() {
    this.checkboxTargets.forEach((checkbox) => {
      checkbox.checked = false;
    });
    this.selectingValue = false;
  }

  cardClick(event) {
    if (!this.selectingValue) return;

    event.preventDefault();
    const checkbox = this.checkboxTargets.find(
      (box) => box.value === String(event.params.id),
    );
    if (!checkbox) return;

    checkbox.checked = !checkbox.checked;
    this.update();
  }

  update() {
    const count = this.checkboxTargets.filter((box) => box.checked).length;
    if (this.hasCountTarget) {
      this.countTarget.textContent =
        count === 0
          ? this.noneLabelValue
          : this.countLabelValue.replace("%{count}", count);
    }
    this.actionTargets.forEach((button) => {
      button.disabled = count < 2;
    });
  }

  selectingValueChanged() {
    const selecting = this.selectingValue;
    this.browseTargets.forEach((element) => {
      element.hidden = selecting;
    });
    this.selectTargets.forEach((element) => {
      element.hidden = !selecting;
    });
    this.checkboxTargets.forEach((checkbox) => {
      checkbox.hidden = !selecting;
    });
    this.update();
  }
}
