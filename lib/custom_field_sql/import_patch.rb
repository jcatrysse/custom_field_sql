# frozen_string_literal: true

module CustomFieldSql
  # Redmine leaves a list field empty when the text in the file is not one of its
  # options. For a sql field the text is kept, so the validation refuses the row,
  # unless the field is never checked.
  module ImportPatch
    private

    def build_object(row, item)
      object = super
      object.custom_field_values.each do |field_value|
        field = field_value.custom_field
        next unless field.format.is_a?(CustomFields::Formats::Sql) && field_value_editable?(object, field_value)
        next if field.format.value_check(field) == 'never'

        unknown = field.format.unknown_keywords(field, row_value(row, "cf_#{field.id}"), object)
        next if unknown.empty?

        field_value.value = field.multiple? ? Array.wrap(field_value.value) + unknown : unknown.first
      end
      object
    end

    def field_value_editable?(object, field_value)
      !object.respond_to?(:editable_custom_field_values) || object.editable_custom_field_values(user).include?(field_value)
    end
  end
end
