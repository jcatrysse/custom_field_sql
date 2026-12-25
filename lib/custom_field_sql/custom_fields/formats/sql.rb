module CustomFieldSql
  module CustomFields
    module Formats

      # When the server checks a value against the query: when it changes, or never.
      module ValueCheck
        MODES = %w(changed never)

        def value_check(custom_field)
          MODES.include?(custom_field.value_check) ? custom_field.value_check : 'changed'
        end
      end

      class SqlSearch < Redmine::FieldFormat::StringFormat
        include ValueCheck
        add 'sql_search'
        field_attributes :sql, :form_params, :search_by_click, :db_config, :strict_selection, :strict_error_message, :multi_select, :value_check
        self.form_partial = 'custom_fields/formats/sql'

        # With multi select the value is a JSON array of strings, shown as a
        # comma separated list; anything else is shown as it is.
        def self.multi_values(value)
          values = JSON.parse(value.to_s) rescue nil
          values.map(&:to_s) if values.is_a?(Array)
        end

        def formatted_value(view, custom_field, value, customized=nil, html=false)
          values = custom_field.multi_select.to_s == '1' && self.class.multi_values(value)
          values ? values.join(', ') : super
        end

        # With strict selection a value that changes must be one the search finds, unless the
        # field is never checked. A save does not wait for an external database (db_config).
        def validate_custom_value(custom_value)
          errors = super
          field = custom_value.custom_field
          return errors if errors.any? || custom_value.customized.nil? || value_check(field) == 'never'
          return errors if field.strict_selection.to_s != '1' || field.db_config.present?

          query = SearchQuery.new(field, custom_value.customized)
          added = entries(field, custom_value.value) - entries(field, custom_value.value_was)
          added.all? { |value| query.offers?(value) } ? errors : [::I18n.t('activerecord.errors.messages.inclusion')]
        end

        def entries(custom_field, value)
          values = self.class.multi_values(value) if custom_field.multi_select.to_s == '1'
          (values || [value.to_s]).reject(&:blank?)
        end
        private :entries

        def select_default_value(custom_field, object = nil)
          return if custom_field.default_value.blank?
          params = { tracker_id: 'null', project_id: 'null' }
          if object && object.is_a?(Issue)
            params[:tracker_id] = object.tracker_id || 'null'
            params[:project_id] = object.project_id || 'null'
          end
          value = ActiveRecord::Base.connection.select_value(custom_field.default_value % params)
          value = [value.to_s].to_json if custom_field.multi_select.to_s == '1' && value.to_s != '' && !self.class.multi_values(value)
          value
        end
      end

      class Sql < Redmine::FieldFormat::List
        include ValueCheck
        add 'sql'
        field_attributes :sql, :value_check
        self.form_partial = 'custom_fields/formats/sql'

        def possible_values_options(custom_field, object = nil)
          sql = custom_field.sql
          return [] unless sql

          if object
            obj = object
            obj = obj.first if obj.is_a?(Array)
            if obj && (obj.class.to_s + 'CustomField') == custom_field.class.to_s
              sql = sql.gsub('%id%', obj.id.nil? ? 'null' : obj.id.to_s)
            else
              sql = sql.gsub('%id%', 'null')
            end
          end

          result = ActiveRecord::Base.connection.select_all(sql)
          result.rows
        end

        # A stored value the query no longer returns stays selected in the form.
        def possible_custom_value_options(custom_value)
          options = super
          options + (stored_values(custom_value) - options.map { |option| option.last.to_s }).zip
        end

        # A value that changes must be one the form offers, unless the field is never checked.
        def validate_custom_value(custom_value)
          errors = super
          added = Array.wrap(custom_value.value).map(&:to_s).reject(&:blank?) - stored_values(custom_value)
          return errors if errors.any? || added.empty? || custom_value.customized.nil?
          return errors if value_check(custom_value.custom_field) == 'never'

          # in a savepoint: a query that fails must not break the save around it
          options = ActiveRecord::Base.transaction(requires_new: true) do
            possible_values_options(custom_value.custom_field, custom_value.customized)
          end
          (added - options.map { |option| option.last.to_s }).any? ? [::I18n.t('activerecord.errors.messages.inclusion')] : errors
        rescue ActiveRecord::StatementInvalid => e
          Rails.logger.error("custom_field_sql: the query of field #{custom_value.custom_field.id} failed: #{e.message}")
          [::I18n.t('activerecord.errors.messages.inclusion')]
        end

        # As Redmine's, for options that are numbers too.
        def value_from_keyword(custom_field, keyword, object)
          options = possible_values_options(custom_field, object)
          parse_keyword(custom_field, keyword) do |text|
            option = options.detect { |o| text.casecmp?(o.first.to_s) }
            option && option.last.to_s
          end
        end

        # The parts of an imported text that are not the label of an option.
        def unknown_keywords(custom_field, text, object)
          return [] if text.blank?

          known = []
          labels = possible_values_options(custom_field, object).map { |option| option.first.to_s }
          parse_keyword(custom_field, text) { |keyword| known << keyword if labels.any? { |label| keyword.casecmp?(label) } }
          return known.empty? ? [text] : [] unless custom_field.multiple?

          text.split(',').map(&:strip).reject(&:blank?) - known.flat_map { |keyword| keyword.split(',').map(&:strip) }
        end

        def stored_values(custom_value)
          Array.wrap(custom_value.value_was).map(&:to_s).reject(&:blank?)
        end
        private :stored_values

        def group_statement(custom_field)
          order_statement(custom_field)
        end

        def validate_custom_field(custom_field)
          errors = []
          #errors << [:language, :blank] if custom_field.language.blank?
          errors
        end
      end

    end
  end
end
