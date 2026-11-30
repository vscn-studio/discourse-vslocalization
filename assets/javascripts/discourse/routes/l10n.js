import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";

export default class L10nRoute extends DiscourseRoute {
  queryParams = Object.fromEntries(
    ["tab", "q", "contributor", "progress", "sort", "page"].map((name) => [
      name,
      { refreshModel: true },
    ])
  );

  async model(filters) {
    return {
      ...(await ajax("/l10n/catalog.json", { data: filters })),
      filters,
    };
  }

  titleToken() {
    return i18n("vsl.title");
  }
}
