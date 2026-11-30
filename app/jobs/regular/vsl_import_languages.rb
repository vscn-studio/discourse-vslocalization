# frozen_string_literal: true

module ::Jobs
  # Jobs queued before file uploads were introduced can still refresh the catalog details.
  class VslImportLanguages < VslFetchModMetadata
  end
end
