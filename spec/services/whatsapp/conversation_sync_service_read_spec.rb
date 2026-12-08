# frozen_string_literal: true

require 'rails_helper'

# A reply sent from the WhatsApp Business App (coexistence echo) means the agent
# read the conversation on the phone, so the CRM must stop showing it as unread.
RSpec.describe Whatsapp::ConversationSyncService do
  let(:channel) do
    Channel::Whatsapp.new(phone_number: '+5562998065588', provider: 'whatsapp_cloud', provider_config: {}).tap { |c| c.save!(validate: false) }
  end
  let(:inbox) { Inbox.create!(name: 'WA', channel: channel) }
  let(:contact) { Contact.create!(name: 'Lead', phone_number: '+556299990000') }
  let(:contact_inbox) { ContactInbox.create!(contact: contact, inbox: inbox, source_id: '556299990000') }
  let(:conversation) { Conversation.create!(inbox: inbox, contact: contact, contact_inbox: contact_inbox) }
  let(:replied_at) { Time.zone.at(10.minutes.ago.to_i) }

  def incoming(at)
    conversation.messages.create!(inbox: inbox, sender: contact, message_type: :incoming, content: 'oi', created_at: at)
  end

  def echo(at: replied_at, id: 'wamid.echo')
    message = { id: id, from: '5562998065588', to: '556299990000', timestamp: at.to_i.to_s, type: 'text', text: { body: 'resposta' } }
    params = { entry: [{ changes: [{ field: 'smb_message_echoes', value: { message_echoes: [message] } }] }] }
    described_class.new(inbox: inbox, params: params.with_indifferent_access).perform
  end

  it 'marks earlier messages as read and tells open CRM tabs' do
    incoming(replied_at - 1.minute)
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original

    echo

    expect(conversation.messages.outgoing.count).to eq(1)
    expect(conversation.reload.unread_incoming_messages_count).to eq(0)
    expect(Rails.configuration.dispatcher).to have_received(:dispatch)
      .with(Events::Types::CONVERSATION_READ, anything, conversation: conversation)
  end

  it 'keeps messages received after the reply unread' do
    incoming(replied_at - 1.minute)
    incoming(replied_at + 1.minute)

    echo

    expect(conversation.reload.unread_incoming_messages_count).to eq(1)
  end

  it 'never moves the last seen time backwards' do
    seen_at = Time.zone.at(1.minute.ago.to_i)
    conversation.update!(agent_last_seen_at: seen_at)

    echo

    expect(conversation.reload.agent_last_seen_at).to eq(seen_at)
  end
end
