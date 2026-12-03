# frozen_string_literal: true

# Applies one SaaS account event (conta_criada, teste_iniciado, assinatura_paga,
# assinatura_cancelada, parceiro) to the CRM:
# - finds or creates the contact (SaasAccounts::ContactMatcher);
# - merges the account status into contacts.custom_attributes;
# - adds the partner label for `parceiro`;
# - creates or moves the card in the configured pipeline, forward only (except
#   cancellation), through PipelineItem#move_to_stage so pipeline_item.updated
#   webhooks fire;
# - queues the Conversions API event for contacts that came from a
#   Click-to-WhatsApp ad (MetaConversions::Tracker.account_event).
# Each event_id is applied once (log in additional_attributes.saas_events plus a
# Redis lock against concurrent deliveries).
class SaasAccounts::EventService
  STATUSES = {
    'conta_criada' => 'cadastrado',
    'teste_iniciado' => 'teste',
    'assinatura_paga' => 'assinante',
    'assinatura_cancelada' => 'cancelado'
  }.freeze
  # Conversions API event keys (MetaConversions::Config::DEFAULT_EVENT_NAMES).
  META_EVENTS = {
    'conta_criada' => 'registration',
    'teste_iniciado' => 'trial',
    'assinatura_paga' => 'subscription'
  }.freeze
  LOCK_TTL = 60
  LOG_LIMIT = 30

  Result = Struct.new(:status, :contact, :created, keyword_init: true)

  # params: event, event_id, meta_event_id, occurred_at, account_id, email, phone,
  # name, plan, value, currency, trial_ends_at, predicted_ltv
  def initialize(params, settings: SaasAccounts::Settings.current)
    @params = params.to_h.with_indifferent_access
    @settings = settings
  end

  def perform
    lock_key = "saas_account_events:#{event_id}"
    return Result.new(status: :in_progress) unless Redis::Alfred.set(lock_key, 1, nx: true, ex: LOCK_TTL)

    begin
      process
    ensure
      Redis::Alfred.delete(lock_key)
    end
  end

  private

  def process
    match = SaasAccounts::ContactMatcher.new(email: @params[:email], phone: @params[:phone], name: @params[:name]).call
    contact = match.contact
    return Result.new(status: :duplicate, contact: contact, created: false) if processed?(contact)

    ActiveRecord::Base.transaction do
      contact.lock!
      update_contact(contact)
      contact.add_labels([@settings.partner_label]) if event == 'parceiro'
      update_pipeline(contact)
    end
    track_conversion(contact)
    Result.new(status: :processed, contact: contact, created: match.created)
  end

  def event
    @params[:event].to_s
  end

  def event_id
    @params[:event_id].to_s
  end

  def occurred_at
    @occurred_at ||= begin
      parsed = Time.zone.parse(@params[:occurred_at].to_s) if @params[:occurred_at].present?
      parsed && parsed <= Time.current ? parsed : Time.current
    rescue ArgumentError
      Time.current
    end
  end

  def processed?(contact)
    (contact.additional_attributes || {}).dig('saas_events', event_id).present?
  end

  def update_contact(contact)
    contact.email = email if contact.email.blank? && email.present?
    contact.custom_attributes = (contact.custom_attributes || {}).merge(account_attributes(contact))
    contact.additional_attributes = with_event_log(contact)
    contact.save!
  end

  def email
    @params[:email].to_s.strip.downcase.presence
  end

  def account_attributes(contact)
    attrs = {
      'saas_source' => @settings.source,
      'saas_account_id' => @params[:account_id].presence,
      'saas_plan' => @params[:plan].presence,
      'saas_trial_ends_at' => @params[:trial_ends_at].presence,
      'saas_last_event' => event,
      'saas_last_event_at' => occurred_at.iso8601
    }
    attrs['saas_status'] = STATUSES[event] if STATUSES.key?(event)
    attrs['saas_email'] = email if email.present? && contact.email.present? && contact.email.casecmp(email) != 0
    attrs.compact
  end

  def with_event_log(contact)
    attrs = (contact.additional_attributes || {}).deep_dup
    log = (attrs['saas_events'] || {}).merge(
      event_id => { 'event' => event, 'received_at' => Time.current.iso8601,
                    'click_id' => MetaConversions::Identity.new(contact).ctwa_clid.present? }
    )
    attrs['saas_events'] = log.to_a.last(LOG_LIMIT).to_h
    attrs
  end

  def update_pipeline(contact)
    target = STATUSES.key?(event) ? @settings.stage_for(event) : nil
    return if target.nil?

    item = current_item(contact)
    if item.nil?
      PipelineItem.create!(pipeline: target.pipeline, pipeline_stage: target, contact: contact, entered_at: Time.current)
    elsif move?(item.pipeline_stage, target)
      item.move_to_stage(target)
    end
  end

  # The contact's active card in the pipeline: a lead card, or the card of one of
  # its conversations.
  def current_item(contact)
    pipeline = @settings.pipeline
    PipelineItem.active.where(pipeline: pipeline, contact_id: contact.id)
                .or(PipelineItem.active.where(pipeline: pipeline, conversation_id: contact.conversations.select(:id)))
                .order(updated_at: :desc).first
  end

  # Cards only move forward. Cancellation goes to its stage wherever the card is.
  # A won (completed) card never moves back. Lost (cancelled) cards and parking
  # stages placed after the paid stage (e.g. nurturing) count as re-engaged.
  def move?(current, target)
    return false if current.id == target.id
    return true if event == 'assinatura_cancelada'
    return false if current.stage_completed?
    return true if current.stage_cancelled?

    paid = @settings.stage_for('assinatura_paga')
    return true if paid && current.position > paid.position

    current.position < target.position
  end

  def track_conversion(contact)
    meta_event = META_EVENTS[event]
    return if meta_event.nil?

    MetaConversions::Tracker.account_event(
      contact, meta_event,
      meta_event_id: @params[:meta_event_id].presence || event_id,
      occurred_at: occurred_at,
      value: @params[:value].presence&.to_f,
      currency: @params[:currency].presence,
      predicted_ltv: @params[:predicted_ltv].presence&.to_f
    )
  end
end
