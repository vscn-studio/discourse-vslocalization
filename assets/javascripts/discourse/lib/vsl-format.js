import { i18n } from "discourse-i18n";

export function options(...values) {
  return values.map((value) => ({ value, label: i18n("vsl." + value) }));
}

export function displayDate(value) {
  return new Date(value).toLocaleString(
    document.documentElement.lang || undefined
  );
}

export function stateLabel(entry) {
  return i18n(
    "vsl." +
      (entry.confirmed
        ? "confirmed"
        : entry.target?.trim()
          ? "review"
          : "untranslated")
  );
}
