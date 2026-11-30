import { apiInitializer } from "discourse/lib/api";
import { i18n } from "discourse-i18n";

export default apiInitializer((api) => {
  if (!api.container.lookup("service:site-settings").vslocalization_enabled) {
    return;
  }
  api.addCommunitySectionLink({
    name: "vs-localization",
    route: "l10n",
    icon: "language",
    title: i18n("vsl.title"),
    text: i18n("vsl.sidebar"),
  });
});
