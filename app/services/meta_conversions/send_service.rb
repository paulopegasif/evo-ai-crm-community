# frozen_string_literal: true

# Sends one event to the Conversions API and records it on the contact
# (additional_attributes.meta_capi.<key>) so it is never sent twice.
class MetaConversions::SendService
  class RetryableError < StandardError; end

  def initialize(contact:, event:, key:, event_time:, value: nil, options: {}) # rubocop:disable Metrics/ParameterLists
    @contact = contact
    @event = event.to_s
    @key = key
    @value = value
    @event_time = event_time.to_i
    @options = (options || {}).to_h.stringify_keys
  end

  def perform
    return :disabled unless MetaConversions::Config.enabled?
    return :duplicate if MetaConversions::Tracker.sent?(@contact.reload, @key)

    identity = MetaConversions::Identity.new(@contact)
    return :no_identity unless identity.sendable?
    return :no_identity if @options['click_id_only'] && identity.ctwa_clid.blank?

    handle(post(identity))
  end

  def payload(identity)
    event = {
      event_name: event_name,
      event_time: @event_time,
      event_id: @options['event_id'].presence || "#{@contact.id}:#{@key}",
      action_source: 'business_messaging',
      messaging_channel: 'whatsapp',
      user_data: identity.user_data
    }
    data = custom_data
    event[:custom_data] = data if data.any?
    event
  end

  private

  def custom_data
    amounts = {}
    amounts[:value] = @value.to_f.round(2) if @value.present?
    amounts[:predicted_ltv] = @options['predicted_ltv'].to_f.round(2) if @options['predicted_ltv'].present?
    return {} if amounts.empty?

    { currency: @options['currency'].presence || MetaConversions::Config.currency }.merge(amounts)
  end

  def post(identity)
    response = MetaConversions::Api.post_events([payload(identity)])
    raise RetryableError, "HTTP #{response.code}: #{response.body.to_s.first(300)}" if response.code == 429 || response.code >= 500

    response
  end

  def handle(response)
    body = MetaConversions::Api.parse(response.body)
    if response.success?
      record('sent_at' => Time.current.iso8601, 'event' => event_name, 'events_received' => body['events_received'])
      return :sent
    end

    # 4xx: the payload or the setup is wrong; retrying the same event would fail again.
    error = (body.dig('error', 'message') || response.body).to_s.first(300)
    Rails.logger.error("MetaConversions::SendService #{event_name} for contact #{@contact.id} rejected: #{error}")
    record('failed_at' => Time.current.iso8601, 'event' => event_name, 'error' => error)
    :rejected
  end

  def event_name
    MetaConversions::Config.event_name(@event)
  end

  def record(entry)
    @contact.with_lock do
      attrs = (@contact.additional_attributes || {}).deep_dup
      attrs['meta_capi'] = (attrs['meta_capi'] || {}).merge(@key => entry)
      @contact.update_columns(additional_attributes: attrs) # rubocop:disable Rails/SkipsModelValidations
    end
  end
end
