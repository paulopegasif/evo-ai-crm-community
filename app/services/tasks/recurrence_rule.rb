# frozen_string_literal: true

module Tasks
  # Regra de recorrência (D11), guardada em tasks.recurrence:
  #   { "freq" => "daily"|"weekly"|"monthly", "interval" => 1,
  #     "by_weekday" => [1, 3] (0 = domingo; semanal, ou mensal com by_setpos),
  #     "by_monthday" => 15 (mensal), "by_setpos" => 2 (mensal: 2ª <dia da semana>; -1 = última),
  #     "until" => "2027-03-31" }
  class RecurrenceRule
    FREQS = %w[daily weekly monthly].freeze

    attr_reader :errors

    def self.normalize(raw)
      return nil if raw.blank?

      rule = new(raw)
      rule.valid? ? rule.to_h : (raise ArgumentError, rule.errors.join(', '))
    end

    def initialize(raw)
      raw = raw.to_h.stringify_keys
      @freq = raw['freq'].to_s
      @interval = [raw['interval'].to_i, 1].max
      @by_weekday = Array(raw['by_weekday']).map(&:to_i).select { |d| d.between?(0, 6) }.uniq.sort
      @by_monthday = raw['by_monthday'].presence&.to_i
      @by_setpos = raw['by_setpos'].presence&.to_i
      @until = raw['until'].present? ? Date.parse(raw['until'].to_s) : nil
      @errors = []
    rescue Date::Error
      @errors = ['data final inválida']
    end

    def valid?
      @errors << 'frequência inválida' unless FREQS.include?(@freq)
      @errors << 'dia do mês inválido' if @by_monthday && !@by_monthday.between?(1, 31)
      @errors << 'posição inválida' if @by_setpos && ![-1, 1, 2, 3, 4].include?(@by_setpos)
      @errors.empty?
    end

    def to_h
      { 'freq' => @freq, 'interval' => @interval, 'by_weekday' => @by_weekday.presence,
        'by_monthday' => @by_monthday, 'by_setpos' => @by_setpos, 'until' => @until&.iso8601 }.compact
    end

    # Próxima data estritamente depois de `from` (Date), ou nil se passou de `until`.
    def next_after(from)
      candidate = case @freq
                  when 'daily' then from + @interval
                  when 'weekly' then next_weekly(from)
                  when 'monthly' then next_monthly(from)
                  end
      return nil if candidate.nil? || (@until && candidate > @until)

      candidate
    end

    private

    def next_weekly(from)
      days = @by_weekday.presence || [from.wday]
      # Mesma semana, depois de `from`.
      later = days.find { |d| d > from.wday }
      return from + (later - from.wday) if later

      week_start = from - from.wday + (7 * @interval)
      week_start + days.first
    end

    def next_monthly(from)
      month = from.beginning_of_month >> @interval
      if @by_setpos && @by_weekday.any?
        nth_weekday(month, @by_weekday.first, @by_setpos)
      else
        day = @by_monthday || from.day
        Date.new(month.year, month.month, [day, month.end_of_month.day].min)
      end
    end

    def nth_weekday(month, wday, pos)
      if pos.negative?
        last = month.end_of_month
        last - ((last.wday - wday) % 7)
      else
        first = month + ((wday - month.wday) % 7)
        first + (7 * (pos - 1))
      end
    end
  end
end
