# frozen_string_literal: true

module ::DiscourseVsLocalization
  module TranslationCredits
    # Keys preserve the first spelling and position. A linked credit takes precedence over a bare name.
    def self.parse(text, separator: "、")
      raise GithubFork::Error, "file" if text && !text.valid_encoding?
      credits = {}
      text.to_s.delete_prefix("\uFEFF").each_line do |line|
        line = line.strip
        if (link = line.match(/\A\[([^\[\]]+)\]\((https?:\/\/[^\s<>]+)\)\z/))
          name = link[1].strip
          next if name.empty?
          credit = credits[name.downcase] ||= [name, nil]
          credit[1] ||= link[2]
        else
          line.split(separator).each do |part|
            name = part.strip
            credits[name.downcase] ||= [name, nil] if name.present?
          end
        end
      end
      credits
    end

    def self.merge(original, additions)
      credits = parse(original)
      profiles = credits.values.filter_map(&:last).to_set
      changed = 0
      additions.each do |name, url|
        key = name.downcase
        existing = credits[key]
        next if existing && (existing.last || url.nil?)
        next if url && !profiles.add?(url)
        credits[key] = [existing&.first || name, url]
        changed += 1
      end
      return if changed.zero?
      ending = original&.include?("\r\n") ? "\r\n" : "\n"
      lines = credits.values.map { |name, url| url ? "[#{name}](#{url})" : name }
      content = lines.join(ending) + ending
      content = "\uFEFF#{content}" if original&.start_with?("\uFEFF")
      { content: content, changed: changed }
    end
  end
end
