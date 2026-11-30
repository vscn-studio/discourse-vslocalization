import { ajax } from "discourse/lib/ajax";
import DiscourseRoute from "discourse/routes/discourse";

export default class L10nProjectRoute extends DiscourseRoute {
  queryParams = {
    q: { refreshModel: true },
    state: { refreshModel: true },
    page: { refreshModel: true },
  };

  async model({ project_id, ...filters }) {
    return {
      ...(await ajax("/l10n/" + project_id + "/entries.json", {
        data: filters,
      })),
      filters,
    };
  }

  titleToken() {
    return this.currentModel?.project.name;
  }
}
