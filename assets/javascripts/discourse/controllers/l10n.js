import { tracked } from "@glimmer/tracking";
import Controller from "@ember/controller";

export default class L10nController extends Controller {
  @tracked tab = "active";
  @tracked q = "";
  @tracked contributor = "";
  @tracked progress = "";
  @tracked sort = "";
  @tracked page = 1;
  queryParams = ["tab", "q", "contributor", "progress", "sort", "page"];
}
