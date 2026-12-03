# frozen_string_literal: true

# Ingress for account lifecycle events pushed by a SaaS sold by the install
# (PeriJus on Elph): POST /api/v1/saas_account_events.
#
# Authenticated by the integration's own token (Authorization: Bearer <token>),
# compared in constant time against the digest in InstallationConfig
# SAAS_ACCOUNT_EVENTS — not by a CRM user token, so a leak only lets someone
# post account events. Lives under webhooks/ (machine-to-machine ingress), which
# the RBAC guard spec exempts by prefix.
class Api::V1::Webhooks::SaasAccountEventsController < ActionController::API
  before_action :authenticate_integration!
  before_action :validate_payload!

  PERMITTED = %i[event event_id meta_event_id occurred_at account_id email phone name plan value currency
                 trial_ends_at predicted_ltv].freeze

  def create
    result = SaasAccounts::EventService.new(event_params, settings: settings).perform
    if result.status == :in_progress
      return render json: { error: 'event_in_progress', message: 'The same event_id is being processed; retry later.' },
                    status: :conflict
    end

    render json: { status: result.status, contact_id: result.contact.id, created: result.created }, status: :ok
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: 'invalid_record', message: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  private

  def settings
    @settings ||= SaasAccounts::Settings.current
  end

  def authenticate_integration!
    token = request.authorization.to_s[/\ABearer\s+(.+)\z/, 1]
    return render(json: { error: 'unauthorized' }, status: :unauthorized) unless settings.valid_token?(token)
    return if settings.enabled?

    render json: { error: 'integration_disabled' }, status: :service_unavailable
  end

  def validate_payload!
    unless SaasAccounts::Settings::EVENTS.include?(event_params[:event].to_s)
      return render json: { error: 'unknown_event', accepted_events: SaasAccounts::Settings::EVENTS },
                    status: :unprocessable_entity
    end
    return render json: { error: 'missing_event_id' }, status: :unprocessable_entity if event_params[:event_id].blank?
    return if event_params[:email].present? || event_params[:phone].present?

    render json: { error: 'missing_identity', message: 'email or phone is required' }, status: :unprocessable_entity
  end

  def event_params
    @event_params ||= params.permit(*PERMITTED).to_h
  end
end
