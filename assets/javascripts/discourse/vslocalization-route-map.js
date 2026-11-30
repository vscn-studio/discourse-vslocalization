export default function () {
  this.route("l10n");
  this.route("l10n-project", { path: "/l10n/:project_id" });
}
