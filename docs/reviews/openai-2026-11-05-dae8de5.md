# OpenAI review dae8de5

Model `gpt-5`, range `52712ed382..dae8de5`, 36 file(s), 2 request(s), 91966 tokens.

Add a `Resolution:` line under every finding: fixed in <commit>, or why not.

## Part 1 of 2

Major, app/controllers/custom_sql_search_controller.rb:88
UserCustomField authorization does not check visibility, allowing suggestions for hidden user fields to any logged-in user
Resolution: not changed here. Outside this task (string literal fix); range covers the whole migration branch. Reported to the coordinator as a follow-up.
Scenario: Create a User custom field with Visible unchecked (hidden from users) and Editable checked. As a non-admin logged-in user, call /custom_sql_search/search?custom_field_id=<id> (no project_id needed for a user CF). Because the UserCustomField branch only checks user.admin? || (user.logged? && @custom_field.editable?), the endpoint returns suggestions even though the field is not visible to that user anywhere in the UI.
Fix: Require visibility as well. For user fields, use the core visibility predicate. For example:
when UserCustomField
  @custom_field.visible? && (user.admin? || (user.logged? && @custom_field.editable?))
or, if Redmine provides visible_by? for user fields, use that with the current user.

Major, lib/custom_sql_search_hook.rb:28
Building form_params with Hash[] crashes on lines without "=" (ArgumentError), causing HTTP 500 on issue/bulk edit forms
Resolution: not a defect. Hash[] accepts one-element pairs; covered by test_blank_and_comment_lines_in_form_params, which passes. The flagged line 28 is the `html <<` literal, fixed in this commit.
Problem: p = Hash[field.form_params.to_s.each_line.map {|str| str.split("=", 2) }] assumes every line is a key=value pair. A blank line or a comment line yields a 1-element array, which makes Hash[] raise ArgumentError ("wrong element count") and breaks page rendering.
Scenario: Administrator saves a sql_search field with form params:
p0=$('#issue_subject').val()
# comment
The issue new/edit form (and bulk edit) raises 500 when rendering the hook.
Fix: Filter out invalid lines and whitespace, or build the hash safely. For example:
pairs = field.form_params.to_s.each_line.filter_map do |str|
  k, v = str.split('=', 2)
  k && v ? [k.strip, v] : nil
end
p = pairs.to_h

Minor, app/views/custom_fields/formats/_sql.html.erb:6
“Multiple selection” checkbox shown for the sql (list) format where it has no effect
Problem: The partial _sql.html.erb is used for both sql and sql_search formats. Adding <%= f.check_box :multi_select %> exposes the setting on sql fields, but the backend only implements multi_select for sql_search. This can confuse admins and suggests a behavior that won’t work.
Scenario: Administrator creates an sql (list) field and enables “multiple selection” expecting multiple values; only a single value is ever stored and shown.
Fix: Render the checkbox only for sql_search fields. For example, guard it:
<% if @custom_field.field_format == 'sql_search' %>
  <p><%= f.check_box :multi_select %></p>
<% end %>
Alternatively, split the partials per format and assign form_partial accordingly.
Resolution: not a defect. The checkbox sits inside the `if field_format == "sql_search"` block of the partial. Outside this task.

## Part 2 of 2

No findings.
