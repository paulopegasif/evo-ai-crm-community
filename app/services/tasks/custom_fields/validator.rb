# frozen_string_literal: true

module Tasks
  module CustomFields
    # Valida e normaliza `custom_fields` (chave = id da definição) pelo tipo (D4).
    # Chaves desconhecidas são descartadas; valor vazio remove a chave.
    class Validator
      Result = Struct.new(:values, :errors)
      MAX_TEXT = 10_000

      def initialize(space, target)
        @definitions = space.field_definitions.where(target: target).index_by(&:id)
      end

      def call(raw)
        values = {}
        errors = []
        raw.to_h.each do |key, value|
          definition = @definitions[key.to_s]
          next if definition.nil?
          next if blank_value?(value)

          normalized, error = normalize(definition, value)
          if error
            errors << "#{definition.name}: #{error}"
          else
            values[definition.id] = normalized
          end
        end
        Result.new(values, errors)
      end

      private

      def blank_value?(value)
        value.nil? || (value.respond_to?(:empty?) && value.empty?)
      end

      def normalize(definition, value)
        case definition.field_type
        when 'text' then text(value)
        when 'number' then number(value)
        when 'date' then date(value)
        when 'select' then choice(definition, value)
        when 'multi_select' then multi(definition, value)
        when 'person' then person(value)
        when 'url' then url(value)
        when 'checkbox' then [ActiveModel::Type::Boolean.new.cast(value) == true, nil]
        end
      end

      def text(value)
        str = value.to_s
        str.length > MAX_TEXT ? [nil, 'texto longo demais'] : [str, nil]
      end

      def number(value)
        return [value, nil] if value.is_a?(Numeric)

        str = value.to_s.strip.tr(',', '.')
        str.match?(/\A-?\d+(\.\d+)?\z/) ? [str.include?('.') ? str.to_f : str.to_i, nil] : [nil, 'número inválido']
      end

      def date(value)
        [Date.iso8601(value.to_s).iso8601, nil]
      rescue ArgumentError, Date::Error
        [nil, 'data inválida']
      end

      def choice(definition, value)
        definition.option_ids.include?(value.to_s) ? [value.to_s, nil] : [nil, 'opção inválida']
      end

      def multi(definition, value)
        ids = Array(value).map(&:to_s).uniq
        (ids - definition.option_ids).empty? ? [ids, nil] : [nil, 'opção inválida']
      end

      def person(value)
        ids = Array(value).map(&:to_s).uniq
        User.where(id: ids).count == ids.size ? [ids, nil] : [nil, 'usuário inválido']
      end

      def url(value)
        str = value.to_s.strip
        str.match?(%r{\Ahttps?://\S+\z}i) && str.length <= 2048 ? [str, nil] : [nil, 'URL inválida']
      end
    end
  end
end
