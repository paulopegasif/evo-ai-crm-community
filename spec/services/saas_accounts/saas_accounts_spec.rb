# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'SaaS account events' do # rubocop:disable RSpec/DescribeClass
  let!(:user) { User.create!(email: 'admin@elph.com.br', name: 'Admin') }
  let!(:pipeline) { Pipeline.create!(name: 'PeriJus - Vendas & Comercial (SaaS)', pipeline_type: 'sales', created_by: user) }
  let!(:stage_new) { PipelineStage.create!(pipeline: pipeline, name: 'Novo Lead', position: 1) }
  let!(:stage_qualif) { PipelineStage.create!(pipeline: pipeline, name: 'Qualificação & Perfil', position: 2) }
  let!(:stage_trial) { PipelineStage.create!(pipeline: pipeline, name: 'Demonstração / Trial', position: 3) }
  let!(:stage_won) { PipelineStage.create!(pipeline: pipeline, name: 'Fechado Ganho (Assinante)', position: 5, stage_type: 'completed') }
  let!(:stage_lost) { PipelineStage.create!(pipeline: pipeline, name: 'Perdido / Sem Perfil', position: 6, stage_type: 'cancelled') }
  let!(:stage_nurture) { PipelineStage.create!(pipeline: pipeline, name: 'Nutrição (Resend)', position: 7) }
  let(:stages) do
    { 'conta_criada' => stage_new.id, 'teste_iniciado' => stage_trial.id, 'assinatura_paga' => stage_won.id,
      'assinatura_cancelada' => stage_lost.id }
  end
  let(:token) { 'secret-token' }
  let(:capi) do
    { 'META_CAPI_ENABLED' => 'true', 'META_CAPI_DATASET_ID' => '111', 'META_CAPI_ACCESS_TOKEN' => 'tok', 'META_CAPI_WABA_ID' => '222' }
  end

  before do
    allow(MetaConversions::Config).to receive(:env) { |key| capi[key] }
    ActiveJob::Base.queue_adapter.enqueued_jobs.clear
    SaasAccounts::Settings.configure!(enabled: true, source: 'perijus', token_digest: SaasAccounts::Settings.digest(token),
                                      pipeline_id: pipeline.id, stages: stages)
  end

  def meta_jobs
    ActiveJob::Base.queue_adapter.enqueued_jobs.select { |j| j[:job] == MetaConversions::SendEventJob }
  end

  def apply(event, **attrs)
    payload = { event: event, event_id: "#{event}:#{SecureRandom.hex(4)}", meta_event_id: "M:#{event}",
                occurred_at: Time.current.iso8601, account_id: 'org-1', email: 'perito@exemplo.com' }.merge(attrs)
    SaasAccounts::EventService.new(payload).perform
  end

  def card_of(contact)
    PipelineItem.active.find_by(pipeline: pipeline, contact_id: contact.id)
  end

  describe SaasAccounts::Settings do
    it 'checks the token in constant time against the stored digest' do
      settings = described_class.current
      expect(settings).to be_enabled
      expect(settings.valid_token?(token)).to be(true)
      expect(settings.valid_token?('other')).to be(false)
      expect(settings.valid_token?(nil)).to be(false)
      expect(settings.stage_for('teste_iniciado')).to eq(stage_trial)
      expect(settings.stage_for('parceiro')).to be_nil
    end

    it 'rejects a stage outside the pipeline' do
      other = Pipeline.create!(name: 'Outro', pipeline_type: 'sales', created_by: user)
      foreign = PipelineStage.create!(pipeline: other, name: 'X', position: 1)
      expect { described_class.configure!(stages: { 'conta_criada' => foreign.id }) }
        .to raise_error(SaasAccounts::Settings::InvalidSettings, /not in the pipeline/)
    end

    it 'generates a token and stores only its digest' do
      new_token = described_class.generate_token!
      stored = InstallationConfig.find_by(name: 'SAAS_ACCOUNT_EVENTS').value
      expect(stored['token_digest']).to eq(Digest::SHA256.hexdigest(new_token))
      expect(stored.to_json).not_to include(new_token)
      expect(described_class.current.valid_token?(new_token)).to be(true)
    end
  end

  describe SaasAccounts::ContactMatcher do
    it 'matches a WhatsApp contact stored without the nono dígito by a local phone with it' do
      wa = Contact.create!(name: 'Perito WA', phone_number: '+556299990000', additional_attributes: { 'ctwa_clid' => 'clk' })
      result = described_class.new(email: 'novo@exemplo.com', phone: '62999990000').call
      expect(result.contact).to eq(wa)
      expect(result.created).to be(false)
    end

    it 'matches a contact stored with the nono dígito by a phone without it' do
      wa = Contact.create!(name: 'Perito', phone_number: '+5511987654321')
      expect(described_class.new(email: nil, phone: '+55 11 8765-4321').call.contact).to eq(wa)
    end

    it 'prefers e-mail over phone, case-insensitively' do
      by_mail = Contact.create!(name: 'Mail', email: 'Perito@Exemplo.com')
      Contact.create!(name: 'Phone', phone_number: '+5562999990000')
      expect(described_class.new(email: 'perito@exemplo.com', phone: '62999990000').call.contact).to eq(by_mail)
    end

    it 'prefers the candidate with ctwa_clid, then the most recent' do
      ad = Contact.create!(name: 'Anúncio', phone_number: '+556299990000', additional_attributes: { 'ctwa_clid' => 'clk' },
                           last_activity_at: 3.days.ago)
      # Legacy row saved with the nono dígito before normalization (bypasses the model).
      Contact.create!(name: 'Antigo', last_activity_at: 1.day.ago).update_columns(phone_number: '+5562999990000') # rubocop:disable Rails/SkipsModelValidations
      expect(described_class.new(email: nil, phone: '62999990000').call.contact).to eq(ad)
    end

    it 'creates a contact when nothing matches' do
      result = described_class.new(email: 'Nova@Exemplo.com', phone: '62988887777', name: 'Nova Perita').call
      expect(result.created).to be(true)
      expect(result.contact).to have_attributes(name: 'Nova Perita', email: 'nova@exemplo.com')
      expect(result.contact.phone_number).to start_with('+5562')
    end
  end

  describe SaasAccounts::EventService do
    it 'creates the contact, the account attributes and the card on conta_criada' do
      result = apply('conta_criada', name: 'Perita', plan: 'mensal')
      contact = result.contact
      expect(result.status).to eq(:processed)
      expect(contact.custom_attributes).to include('saas_status' => 'cadastrado', 'saas_account_id' => 'org-1',
                                                   'saas_plan' => 'mensal', 'saas_source' => 'perijus')
      expect(card_of(contact).pipeline_stage).to eq(stage_new)
    end

    it 'keeps attributes set by the team and moves the card forward on teste_iniciado' do
      contact = Contact.create!(name: 'P', email: 'perito@exemplo.com', custom_attributes: { 'origem' => 'evento' })
      PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage_new, contact: contact, entered_at: Time.current)
      apply('teste_iniciado', trial_ends_at: '2026-12-16')
      contact.reload
      expect(contact.custom_attributes).to include('origem' => 'evento', 'saas_status' => 'teste', 'saas_trial_ends_at' => '2026-12-16')
      expect(card_of(contact).pipeline_stage).to eq(stage_trial)
    end

    it 'moves the card to won and marks the contact as subscriber on assinatura_paga' do
      apply('teste_iniciado')
      contact = apply('assinatura_paga', value: 97).contact
      expect(contact.reload.custom_attributes['saas_status']).to eq('assinante')
      expect(card_of(contact).pipeline_stage).to eq(stage_won)
    end

    it 'never moves a won card back on a late teste_iniciado' do
      contact = apply('assinatura_paga').contact
      apply('teste_iniciado')
      expect(card_of(contact).pipeline_stage).to eq(stage_won)
    end

    it 'does not move a card back from a later open stage' do
      contact = Contact.create!(name: 'P', email: 'perito@exemplo.com')
      PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage_qualif, contact: contact, entered_at: Time.current)
      apply('conta_criada')
      expect(card_of(contact).pipeline_stage).to eq(stage_qualif)
    end

    it 're-engages cards in lost or nurturing stages' do
      contact = Contact.create!(name: 'P', email: 'perito@exemplo.com')
      item = PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage_nurture, contact: contact, entered_at: Time.current)
      apply('teste_iniciado')
      expect(item.reload.pipeline_stage).to eq(stage_trial)
    end

    it 'moves to the cancellation stage even from won, and leaves the card when no stage is mapped' do
      contact = apply('assinatura_paga').contact
      apply('assinatura_cancelada')
      expect(contact.reload.custom_attributes['saas_status']).to eq('cancelado')
      expect(card_of(contact).pipeline_stage).to eq(stage_lost)

      SaasAccounts::Settings.configure!(stages: stages.merge('assinatura_cancelada' => nil))
      apply('assinatura_paga')
      apply('assinatura_cancelada')
      expect(card_of(contact).pipeline_stage).to eq(stage_won)
    end

    it 'moves the card of a conversation of the contact (promoted lead card)' do
      contact = Contact.create!(name: 'P', email: 'perito@exemplo.com')
      inbox = Inbox.create!(name: 'WA', channel: Channel::Api.create!)
      contact_inbox = ContactInbox.create!(contact: contact, inbox: inbox, source_id: 'src-1')
      conversation = Conversation.create!(inbox: inbox, contact: contact, contact_inbox: contact_inbox)
      item = PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage_new, conversation: conversation, entered_at: Time.current)
      apply('teste_iniciado')
      expect(item.reload.pipeline_stage).to eq(stage_trial)
      expect(PipelineItem.active.where(pipeline: pipeline).count).to eq(1)
    end

    it 'adds the partner label without touching other labels, status or stage' do
      contact = Contact.create!(name: 'P', email: 'perito@exemplo.com', custom_attributes: { 'saas_status' => 'teste' })
      contact.update_labels(%w[perijus-lead respondeu-gmail])
      PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage_trial, contact: contact, entered_at: Time.current)
      apply('parceiro')
      contact.reload
      expect(contact.label_list).to contain_exactly('perijus-lead', 'respondeu-gmail', 'parceiro')
      expect(contact.custom_attributes['saas_status']).to eq('teste')
      expect(card_of(contact).pipeline_stage).to eq(stage_trial)
    end

    it 'applies an event_id once' do
      payload = { event: 'teste_iniciado', event_id: 'evt-1', email: 'perito@exemplo.com', occurred_at: Time.current.iso8601 }
      expect(described_class.new(payload).perform.status).to eq(:processed)
      contact = Contact.from_email('perito@exemplo.com')
      contact.update!(custom_attributes: contact.custom_attributes.merge('saas_status' => 'assinante'))
      expect(described_class.new(payload).perform.status).to eq(:duplicate)
      expect(contact.reload.custom_attributes['saas_status']).to eq('assinante')
    end

    it 'reports in_progress while the same event_id is locked' do
      Redis::Alfred.set('saas_account_events:evt-lock', 1, nx: true, ex: 60)
      result = described_class.new({ event: 'conta_criada', event_id: 'evt-lock', email: 'x@exemplo.com' }).perform
      expect(result.status).to eq(:in_progress)
      expect(Contact.from_email('x@exemplo.com')).to be_nil
    ensure
      Redis::Alfred.delete('saas_account_events:evt-lock')
    end

    it 'fires pipeline_item.updated through the model when the stage changes' do
      contact = Contact.create!(name: 'P', email: 'perito@exemplo.com')
      item = PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage_new, contact: contact, entered_at: Time.current)
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
      apply('teste_iniciado')
      expect(Rails.configuration.dispatcher).to have_received(:dispatch)
        .with('pipeline_item.updated', anything, hash_including(pipeline_item: item))
    end

    describe 'Conversions API' do
      let!(:ad_contact) do
        Contact.create!(name: 'Perito Anúncio', email: 'perito@exemplo.com', additional_attributes: { 'ctwa_clid' => 'ARAk' })
      end

      it 'queues StartTrial with the SaaS event id for a contact from a WhatsApp ad' do
        apply('teste_iniciado', value: 97, predicted_ltv: 1164, meta_event_id: 'StartTrial:abc')
        expect(meta_jobs.size).to eq(1)
        args = meta_jobs.first[:args]
        expect(args[0..3]).to eq([ad_contact.id, 'trial', 'trial', 97.0])
        expect(args[5]).to include('event_id' => 'StartTrial:abc', 'predicted_ltv' => 1164.0, 'click_id_only' => true)
      end

      it 'sends nothing for contacts without ctwa_clid, for partners and cancellations' do
        ad_contact.update_columns(additional_attributes: {}) # rubocop:disable Rails/SkipsModelValidations
        apply('assinatura_paga', value: 97)
        ad_contact.update_columns(additional_attributes: { 'ctwa_clid' => 'ARAk' }) # rubocop:disable Rails/SkipsModelValidations
        apply('parceiro')
        apply('assinatura_cancelada')
        expect(meta_jobs).to be_empty
      end

      it 'sends nothing while the integration is off, but still updates the CRM' do
        capi['META_CAPI_ENABLED'] = 'false'
        contact = apply('assinatura_paga').contact
        expect(meta_jobs).to be_empty
        expect(card_of(contact).pipeline_stage).to eq(stage_won)
      end

      it 'sends one Purchase per contact' do
        apply('assinatura_paga', value: 97)
        sent = ad_contact.reload.additional_attributes.merge('meta_capi' => { 'subscription' => { 'sent_at' => Time.current.iso8601 } })
        ad_contact.update_columns(additional_attributes: sent) # rubocop:disable Rails/SkipsModelValidations
        ActiveJob::Base.queue_adapter.enqueued_jobs.clear
        apply('assinatura_paga', value: 97)
        expect(meta_jobs).to be_empty
      end

      it 'skips events older than 7 days' do
        apply('assinatura_paga', occurred_at: 10.days.ago.iso8601)
        expect(meta_jobs).to be_empty
        expect(ad_contact.reload.custom_attributes['saas_status']).to eq('assinante')
      end

      it 'counts received and click-attributed account events in the stats' do
        apply('teste_iniciado')
        apply('conta_criada', email: 'outro@exemplo.com')
        expect(MetaConversions::Stats.call[:account_events]).to eq(received: 2, with_click_id: 1)
      end
    end
  end
end
