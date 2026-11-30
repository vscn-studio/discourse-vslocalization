import { tracked } from "@glimmer/tracking";
import Controller from "@ember/controller";

export default class L10nProjectController extends Controller {
  @tracked q = "";
  @tracked state = "";
  @tracked page = 1;
  queryParams = ["q", "state", "page"];
}
