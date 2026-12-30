# frozen_string_literal: true

module Tasks
  # Liga/desliga as telas e a API novas de tarefas (InstallationConfig TASKS_ENABLED).
  # A aba de tarefas dos cards de pipeline funciona independentemente da flag.
  module Feature
    CONFIG_KEY = 'TASKS_ENABLED'

    def self.enabled?
      ActiveModel::Type::Boolean.new.cast(GlobalConfigService.load(CONFIG_KEY, 'false').to_s) == true
    end
  end
end
