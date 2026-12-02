# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'

# Echoes (messages sent from the WhatsApp Business App in coexistence) used to
# store Meta's media JSON instead of the file, and large videos sent from the CRM
# failed with 131053. See Whatsapp::ConversationSyncService and
# Whatsapp::Providers::WhatsappCloudService#send_as_document?.
RSpec.describe 'WhatsApp Cloud media fixes' do # rubocop:disable RSpec/DescribeClass
  describe Whatsapp::ConversationSyncService do
    let(:channel) do
      instance_double(Channel::Whatsapp,
                      api_headers: { 'Authorization' => 'Bearer t' },
                      media_url: 'https://graph.facebook.com/v23.0/1822121128912321')
    end
    let(:inbox) { instance_double(Inbox, channel: channel) }
    let(:service) { described_class.new(inbox: inbox, params: {}) }
    let(:audio_bytes) { "OggS\x00binary-audio".b }

    it 'follows the media url returned by Meta and downloads the file itself' do
      stub_request(:get, 'https://graph.facebook.com/v23.0/1822121128912321')
        .to_return(status: 200, headers: { 'Content-Type' => 'application/json' },
                   body: { id: '1822121128912321', url: 'https://lookaside.fbsbx.com/whatsapp_business/attachments/?mid=1',
                           mime_type: 'audio/ogg', file_size: audio_bytes.bytesize }.to_json)
      file_request = stub_request(:get, 'https://lookaside.fbsbx.com/whatsapp_business/attachments/?mid=1')
                     .with(headers: { 'Authorization' => 'Bearer t' })
                     .to_return(status: 200, body: audio_bytes, headers: { 'Content-Type' => 'audio/ogg' })

      file = service.send(:download_echo_attachment_file, '1822121128912321')

      expect(file_request).to have_been_requested
      expect(file.read.b).to eq(audio_bytes)
    end

    it 'raises (so the media info fallback is kept) when the lookup fails' do
      allow(channel).to receive(:authorization_error!)
      stub_request(:get, 'https://graph.facebook.com/v23.0/1822121128912321').to_return(status: 401, body: '{}')

      expect { service.send(:download_echo_attachment_file, '1822121128912321') }.to raise_error(/media lookup failed/)
      expect(channel).to have_received(:authorization_error!)
    end

    it 'raises when Meta answers without a url' do
      stub_request(:get, 'https://graph.facebook.com/v23.0/1822121128912321')
        .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: { id: '1' }.to_json)

      expect { service.send(:download_echo_attachment_file, '1822121128912321') }.to raise_error(/no url/)
    end
  end

  describe Whatsapp::Providers::WhatsappCloudService do
    let(:service) { described_class.new(whatsapp_channel: instance_double(Channel::Whatsapp, provider_config: {})) }

    def attachment_with(content_type:, byte_size:)
      blob = instance_double(ActiveStorage::Blob, content_type: content_type, byte_size: byte_size)
      file = double('AttachmentFile', attached?: true, blob: blob) # rubocop:disable RSpec/VerifiedDoubles
      instance_double(Attachment, file: file)
    end

    it 'sends a 92 MB mp4 as a document (video limit is 16 MB)' do
      expect(service.send(:send_as_document?, attachment_with(content_type: 'video/mp4', byte_size: 96_343_283), 'video')).to be(true)
    end

    it 'keeps a small mp4 as video' do
      expect(service.send(:send_as_document?, attachment_with(content_type: 'video/mp4', byte_size: 5.megabytes), 'video')).to be(false)
    end

    it 'sends a .mov as a document even when small' do
      expect(service.send(:send_as_document?, attachment_with(content_type: 'video/quicktime', byte_size: 2.megabytes), 'video')).to be(true)
    end

    it 'sends images above 5 MB or in other formats as documents' do
      expect(service.send(:send_as_document?, attachment_with(content_type: 'image/png', byte_size: 6.megabytes), 'image')).to be(true)
      expect(service.send(:send_as_document?, attachment_with(content_type: 'image/webp', byte_size: 1.megabyte), 'image')).to be(true)
      expect(service.send(:send_as_document?, attachment_with(content_type: 'image/jpeg', byte_size: 1.megabyte), 'image')).to be(false)
    end

    it 'leaves documents alone' do
      expect(service.send(:send_as_document?, attachment_with(content_type: 'application/pdf', byte_size: 50.megabytes), 'document')).to be(false)
    end
  end
end
