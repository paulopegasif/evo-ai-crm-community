# frozen_string_literal: true

# Finds the CRM contact of a SaaS account: by e-mail (case-insensitive), then by
# phone normalized like the WhatsApp inbound path (Brazilian nono dígito with and
# without), otherwise creates one. Among several candidates it prefers the one
# attributed to a Click-to-WhatsApp ad (ctwa_clid), then the most recent.
class SaasAccounts::ContactMatcher
  BR_LOCAL_LENGTHS = [10, 11].freeze

  Result = Struct.new(:contact, :created, keyword_init: true)

  def initialize(email:, phone:, name: nil)
    @email = email.to_s.strip.downcase.presence
    @phone = phone.to_s.strip.presence
    @name = name.to_s.strip.presence
  end

  def call
    contact = best(by_email) || best(by_phone)
    return Result.new(contact: contact, created: false) if contact

    Result.new(contact: create_contact, created: true)
  end

  # Digits-only variants of the phone as WhatsApp stores it: the normalized form
  # plus the Brazilian number with and without the nono dígito.
  def phone_variants
    digits = @phone.to_s.gsub(/\D/, '')
    return [] if digits.length < 8

    digits = "55#{digits}" if BR_LOCAL_LENGTHS.include?(digits.length) && !digits.start_with?('55')
    normalized = Whatsapp::PhoneNumberNormalizer.call(digits)
    [digits, normalized, nono_digit_variant(normalized)].compact.uniq
  end

  private

  # The Brazilian mobile with the nono dígito added (12 digits) or removed (13).
  def nono_digit_variant(number)
    return unless number.start_with?('55')
    return "#{number[0, 4]}9#{number[4..]}" if number.length == 12

    "#{number[0, 4]}#{number[5..]}" if number.length == 13 && number[4] == '9'
  end

  def by_email
    return Contact.none if @email.blank?

    Contact.where('LOWER(email) = ?', @email)
  end

  def by_phone
    variants = phone_variants
    return Contact.none if variants.empty?

    Contact.where(phone_number: variants.map { |digits| "+#{digits}" })
  end

  def best(scope)
    scope.to_a.max_by do |contact|
      [MetaConversions::Identity.new(contact).ctwa_clid.present? ? 1 : 0, (contact.last_activity_at || contact.created_at).to_i]
    end
  end

  def create_contact
    Contact.create!(
      name: @name || @email || @phone,
      email: @email,
      phone_number: e164_phone,
      type: 'person'
    )
  end

  def e164_phone
    normalized = phone_variants[1]
    normalized.present? && normalized.length.between?(10, 15) ? "+#{normalized}" : nil
  end
end
