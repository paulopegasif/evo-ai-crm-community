# frozen_string_literal: true

namespace :saas_accounts do
  desc 'Generates the SaaS account events integration token (shown once; only its digest is stored)'
  task generate_token: :environment do
    token = SaasAccounts::Settings.generate_token!
    puts 'SaaS account events token (store it in the SaaS secret now, it is not shown again):'
    puts token
  end

  desc 'Shows the SaaS account events settings (without the token)'
  task show: :environment do
    settings = SaasAccounts::Settings.current
    puts "enabled=#{settings.enabled?} source=#{settings.source} pipeline=#{settings.pipeline&.name.inspect}"
    SaasAccounts::Settings::STAGE_EVENTS.each { |event| puts "  #{event} -> #{settings.stage_for(event)&.name.inspect}" }
    puts "  partner_label=#{settings.partner_label}"
  end
end
