# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'POST /api/v1/saas_account_events' do
  let!(:user) { User.create!(email: 'admin@elph.com.br', name: 'Admin') }
  let!(:pipeline) { Pipeline.create!(name: 'PeriJus SaaS', pipeline_type: 'sales', created_by: user) }
  let!(:stage_new) { PipelineStage.create!(pipeline: pipeline, name: 'Novo Lead', position: 1) }
  let(:token) { 'integration-token' }
  let(:headers) { { 'Authorization' => "Bearer #{token}", 'CONTENT_TYPE' => 'application/json' } }
  let(:body) do
    { event: 'conta_criada', event_id: 'conta_criada:org-1', meta_event_id: 'CompleteRegistration:abc',
      occurred_at: Time.current.iso8601, account_id: 'org-1', email: 'perito@exemplo.com', name: 'Perita' }
  end

  before do
    SaasAccounts::Settings.configure!(enabled: true, source: 'perijus', token_digest: SaasAccounts::Settings.digest(token),
                                      pipeline_id: pipeline.id, stages: { 'conta_criada' => stage_new.id })
  end

  def post_event(payload = body, request_headers = headers)
    post '/api/v1/saas_account_events', params: payload.to_json, headers: request_headers
  end

  it 'applies the event and returns the contact id' do
    post_event
    expect(response).to have_http_status(:ok)
    contact = Contact.from_email('perito@exemplo.com')
    expect(response.parsed_body).to include('status' => 'processed', 'contact_id' => contact.id, 'created' => true)
    expect(PipelineItem.active.find_by(contact_id: contact.id).pipeline_stage).to eq(stage_new)
  end

  it 'answers a repeated event_id with 200 without applying it again' do
    post_event
    post_event
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['status']).to eq('duplicate')
  end

  it 'rejects a missing or wrong token with 401 and writes nothing' do
    post_event(body, { 'CONTENT_TYPE' => 'application/json' })
    expect(response).to have_http_status(:unauthorized)
    post_event(body, headers.merge('Authorization' => 'Bearer wrong'))
    expect(response).to have_http_status(:unauthorized)
    expect(Contact.from_email('perito@exemplo.com')).to be_nil
  end

  it 'does not accept a CRM user api_access_token' do
    post_event(body, { 'api_access_token' => 'user-token', 'CONTENT_TYPE' => 'application/json' })
    expect(response).to have_http_status(:unauthorized)
  end

  it 'answers 503 while the integration is disabled' do
    SaasAccounts::Settings.configure!(enabled: false)
    post_event
    expect(response).to have_http_status(:service_unavailable)
  end

  it 'answers 422 with the accepted events for an unknown event' do
    post_event(body.merge(event: 'upgrade'))
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['accepted_events']).to eq(SaasAccounts::Settings::EVENTS)
  end

  it 'answers 422 without event_id or without e-mail and phone' do
    post_event(body.except(:event_id))
    expect(response).to have_http_status(:unprocessable_entity)
    post_event(body.except(:email))
    expect(response.parsed_body['error']).to eq('missing_identity')
  end
end
