import { i18n } from "discourse-i18n";

export default <template>
  <label>
    <span>{{i18n
        (if @required "vsl.language_file" "vsl.optional_language_file")
      }}</span>
    <input
      type="file"
      name="file"
      accept=".zip,.json"
      required={{@required}}
      disabled={{@disabled}}
    />
  </label>
</template>
