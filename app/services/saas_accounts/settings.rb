# frozen_string_literal: true

# Settings of the SaaS account events integration (first user: PeriJus on the
# Elph install), kept in the locked InstallationConfig SAAS_ACCOUNT_EVENTS:
#
#   { "enabled": true, "source": "perijus", "token_digest": "<sha256>",
#     "pipeline_id": "<uuid>",
#     "stages": { "conta_criada": "<stage uuid>", "teste_iniciado": "<stage uuid>",
#                 "assinatura_paga": "<stage uuid>", "assinatura_cancelada": null },
#     "partner_label": "parceiro" }
#
# Only the SHA-256 digest of the integration token is stored; the token itself is
# shown once by `rake saas_accounts:generate_token`.
class SaasAccounts::Settings
  CONFIG_NAME = 'SAAS_ACCOUNT_EVENTS'
  EVENTS = %w[conta_criada teste_iniciado assinatura_paga assinatura_cancelada parceiro].freeze
  STAGE_EVENTS = %w[conta_criada teste_iniciado assinatura_paga assinatura_cancelada].freeze
  DEFAULT_PARTNER_LABEL = 'parceiro'

  class InvalidSettings < StandardError; end

  def self.current
    new(InstallationConfig.find_by(name: CONFIG_NAME)&.value)
  end

  # Validates and stores the settings, keeping keys that are not passed.
  def self.configure!(attributes)
    record = InstallationConfig.find_or_initialize_by(name: CONFIG_NAME)
    merged = (record.persisted? && record.value.is_a?(Hash) ? record.value : {}).merge(attributes.deep_stringify_keys)
    new(merged).validate!
    record.value = merged
    record.locked = true
    record.save!
    new(merged)
  end

  # Returns the new token. Only its digest is stored.
  def self.generate_token!
    token = SecureRandom.hex(32)
    configure!('token_digest' => digest(token))
    token
  end

  def self.digest(token)
    Digest::SHA256.hexdigest(token.to_s)
  end

  def initialize(value)
    @value = (value.is_a?(Hash) ? value : {}).with_indifferent_access
  end

  def enabled?
    @value[:enabled] == true && token_digest.present? && pipeline.present?
  end

  def valid_token?(token)
    return false if token.blank? || token_digest.blank?

    ActiveSupport::SecurityUtils.secure_compare(self.class.digest(token), token_digest)
  end

  def source
    @value[:source].presence || 'saas'
  end

  def token_digest
    @value[:token_digest].presence
  end

  def pipeline
    return @pipeline if defined?(@pipeline)

    @pipeline = @value[:pipeline_id].present? ? Pipeline.find_by(id: @value[:pipeline_id]) : nil
  end

  # The stage an event moves the card to, or nil when the event has no stage.
  def stage_for(event)
    stage_id = (@value[:stages] || {})[event.to_s]
    return nil if stage_id.blank? || pipeline.nil?

    pipeline.pipeline_stages.find_by(id: stage_id)
  end

  def partner_label
    @value[:partner_label].presence || DEFAULT_PARTNER_LABEL
  end

  def validate!
    errors = []
    errors << "pipeline #{@value[:pipeline_id].inspect} not found" if @value[:pipeline_id].present? && pipeline.nil?
    (@value[:stages] || {}).each { |event, stage_id| errors.concat(stage_errors(event, stage_id)) }
    raise InvalidSettings, errors.join('; ') if errors.any?

    true
  end

  private

  def stage_errors(event, stage_id)
    errors = []
    errors << "unknown event #{event}" unless STAGE_EVENTS.include?(event.to_s)
    errors << "stage #{stage_id} of #{event} is not in the pipeline" if stage_id.present? && (pipeline.nil? || stage_for(event).nil?)
    errors
  end
end
