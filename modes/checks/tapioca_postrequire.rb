# frozen_string_literal: true

# Loaded by `tapioca gem --postrequire` right after Rails.application is defined
# and before Tapioca eager-loads Rails engines (SolidCable / SolidCache / SolidQueue),
# ensuring ActiveRecord::Base.configurations is populated (including cache/queue
# fallbacks in SAAS=1 SQLite mode) without modifying /app/config/database.yml.
if defined?(ActiveRecord::Base) && defined?(Rails) && Rails.application
  db_cfg = Rails.application.config.database_configuration.transform_values do |env_cfg|
    next env_cfg unless env_cfg.is_a?(Hash) && env_cfg["primary"].is_a?(Hash)

    env_cfg.merge(
      "cache" => env_cfg["cache"] || env_cfg["primary"],
      "queue" => env_cfg["queue"] || env_cfg["primary"],
      "cable" => env_cfg["cable"] || env_cfg["primary"]
    )
  end
  ActiveRecord::Base.configurations = db_cfg
end
