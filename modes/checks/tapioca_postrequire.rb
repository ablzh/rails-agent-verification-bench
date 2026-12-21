# frozen_string_literal: true

# Loaded by `tapioca gem --postrequire` right after Rails.application is defined
# and before Tapioca eager-loads Rails engines (SolidCable / SolidCache / SolidQueue),
# ensuring ActiveRecord::Base.configurations is populated from database.yml.
if defined?(ActiveRecord::Base) && defined?(Rails) && Rails.application
  ActiveRecord::Base.configurations = Rails.application.config.database_configuration
end
