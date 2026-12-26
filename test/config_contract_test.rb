# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'English'
require_relative '../lib/config_contract'

FIXTURE_ROOT = File.expand_path('fixtures/config', __dir__)

class ExtractKeyPathsTest < Minitest::Test
  def paths(node)
    ConfigContract::Extract.key_paths(node)
  end

  def test_nested_hash_becomes_dotted_paths
    assert_equal %w[a.b.c], paths({ 'a' => { 'b' => { 'c' => 1 } } })
  end

  def test_list_elements_normalize_to_brackets
    node = { 'repos' => [{ 'name' => 'x' }, { 'name' => 'y' }] }
    assert_equal %w[repos[].name], paths(node).uniq
  end

  def test_empty_collection_is_itself_a_leaf
    assert_equal %w[a], paths({ 'a' => [] })
    assert_equal %w[b], paths({ 'b' => {} })
  end

  def test_walk_stops_at_opaque_subtrees
    node = { 'labels' => { 'area' => { 'map' => { 'skills/**' => 'area:skills' } } } }
    assert_equal %w[labels.area.map], paths(node)
  end

  def test_walk_stops_at_extensions
    node = { 'extensions' => { 'foo' => { 'bar' => 1 } } }
    assert_equal %w[extensions], paths(node)
  end

  def test_opaque_list_stays_shallow_for_size_buckets
    node = { 'labels' => { 'size' => { 'buckets' => { 'S' => 50, 'XL' => nil } } } }
    assert_equal %w[labels.size.buckets], paths(node)
  end
end

class ExtractEmptyCollectionPathsTest < Minitest::Test
  def empties(node)
    ConfigContract::Extract.empty_collection_paths(node)
  end

  def test_finds_empty_hash_and_empty_array_leaves_only
    node = { 'a' => [], 'b' => {}, 'c' => 1, 'd' => { 'e' => [] } }
    assert_equal %w[a b d.e].sort, empties(node).sort
  end
end

class ExtractLoadTest < Minitest::Test
  def test_load_returns_parsed_hash
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'c.yaml')
      File.write(path, "a:\n  b: 1\n")
      assert_equal({ 'a' => { 'b' => 1 } }, ConfigContract::Extract.load(path))
    end
  end

  def test_load_raises_a_clear_message_on_malformed_yaml
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'bad.yaml')
      File.write(path, "a:\n  - [unclosed\n")
      err = assert_raises(RuntimeError) { ConfigContract::Extract.load(path) }
      assert_match(/could not parse/, err.message)
      assert_match(/bad\.yaml/, err.message)
    end
  end

  def test_load_of_empty_file_returns_empty_hash
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'empty.yaml')
      File.write(path, '')
      assert_equal({}, ConfigContract::Extract.load(path))
    end
  end

  # Pins that conversion stays YAML.safe_load. An alias carries no tag, so it
  # reaches conversion; safe_load refuses it, node.to_ruby would accept it.
  def test_read_converts_with_the_safe_loader
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'c.yaml')
      File.write(path, "a: &x 1\nb: *x\n")
      err = assert_raises(RuntimeError) { ConfigContract::Extract.read(path) }
      assert_match(/could not parse/, err.message)
    end
  end

  def test_read_of_an_empty_file_is_an_empty_hash
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'c.yaml')
      File.write(path, '')
      assert_equal [{}, []], ConfigContract::Extract.read(path)
    end
  end

  def test_read_returns_parse_violations_instead_of_a_hash
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'c.yaml')
      File.write(path, "a: 1\na: 2\n")
      config, violations = ConfigContract::Extract.read(path)
      assert_nil config
      assert_equal %i[duplicate_key], violations.map(&:rule)
    end
  end
end

# --- repo_relative? / escapes_repo_root?: the privacy-classification primitive ---
class ParseRulesTest < Minitest::Test
  def rules(text) = ConfigContract::ParseRules.violations(text).map(&:rule)
  def keys(text)  = ConfigContract::ParseRules.violations(text).map(&:key)

  def test_a_plain_single_document_is_clean
    assert_empty rules("a: 1\nb:\n  c: 2\n")
  end

  def test_a_leading_marker_or_an_end_marker_is_still_one_document
    assert_empty rules("---\na: 1\n")
    assert_empty rules("a: 1\n...\n")
  end

  def test_an_empty_or_comment_only_file_has_no_parse_violations
    assert_empty rules('')
    assert_empty rules("# only a comment\n")
  end

  def test_a_second_document_is_refused_even_when_empty
    assert_equal %i[multiple_documents], rules("a: 1\n---\nb: 2\n")
    assert_equal %i[multiple_documents], rules("a: 1\n---\n")
    assert_equal ['(document)'], keys("a: 1\n---\nb: 2\n")
  end

  def test_a_repeated_top_level_key_is_refused_with_both_lines
    v = ConfigContract::ParseRules.violations("a: 1\nb: 2\na: 3\n")
    assert_equal %i[duplicate_key], v.map(&:rule)
    assert_equal 'a', v.first.key
    assert_match(/\b1\b/, v.first.message)
    assert_match(/\b3\b/, v.first.message)
  end

  def test_a_repeated_key_is_found_at_depth_and_in_lists
    assert_equal ['x.y'], keys("x:\n  y: 1\n  y: 2\n")
    assert_equal ['scheduled_jobs.jobs[0].name'],
                 keys("scheduled_jobs:\n  jobs:\n    - { name: a, name: b }\n")
  end

  def test_keys_that_resolve_to_the_same_ruby_key_are_duplicates
    assert_includes rules("m:\n  yes: 1\n  true: 2\n"), :duplicate_key
    assert_includes rules("m:\n  ~: 1\n  null: 2\n"), :duplicate_key
    assert_includes rules("m:\n  16: 1\n  0x10: 2\n"), :duplicate_key
  end

  def test_opaque_subtrees_are_checked_too
    assert_equal ['labels.area.map.a/**'],
                 keys("labels:\n  area:\n    map:\n      \"a/**\": x\n      \"a/**\": y\n")
  end

  def test_a_merge_key_is_refused_plain_or_quoted
    assert_equal %i[merge_key], rules("a: 1\n<<: {a: 2}\n")
    assert_equal %i[merge_key], rules("a: 1\n\"<<\": {a: 2}\n")
  end

  def test_any_explicit_tag_is_refused
    assert_includes rules("!!binary aXNzdWVfY2FwdHVyZQ==: 1\n"), :explicit_tag
    assert_includes rules("a: !foo 1\n"), :explicit_tag
    assert_includes rules("a: !ruby/object:Gem::Version {version: '1'}\n"), :explicit_tag
    assert_includes rules("a: !!str 1\n"), :explicit_tag
  end

  # Psych reads these as booleans, nulls or numbers; PyYAML reads them as
  # strings (truthy) or other numbers. Canonical spellings stay allowed.
  def test_a_scalar_two_readers_resolve_differently_is_refused
    %w[fALSE oFF nO tRUE yEs nULL 1:30].each do |v|
      assert_equal %i[ambiguous_scalar], rules("a: #{v}\n"), v
    end
    assert_equal ['a'], keys("a: oFF\n")
  end

  def test_canonical_booleans_and_nulls_pass
    %w[true True TRUE false False FALSE yes Yes YES no No NO on On ON off Off OFF null Null NULL ~].each do |v|
      assert_empty rules("a: #{v}\n"), v
    end
    assert_empty rules("a: \"oFF\"\nb: '1:30'\nc: 30 8 * * *\n")
  end

  def test_inspection_never_instantiates_a_tagged_object
    ObjectSpace.garbage_collect
    before = ObjectSpace.each_object(Gem::Version).count
    ConfigContract::ParseRules.violations("a: !ruby/object:Gem::Version {version: '99.9'}\n")
    assert_operator ObjectSpace.each_object(Gem::Version).count, :<=, before
  end

  def test_a_repeated_complex_key_is_a_duplicate
    assert_includes rules("? [a]\n: 1\n? [a]\n: 2\n"), :duplicate_key
    assert_empty rules("? [a]\n: 1\n? [b]\n: 2\n")
  end

  def test_a_violation_under_a_complex_key_names_that_key
    assert_equal ['[key at line 1].<<'], keys("? [a]\n: {<<: {}}\n")
  end

  def test_a_same_line_duplicate_names_both_columns
    message = ConfigContract::ParseRules.violations("j: { name: a, name: b }\n").first.message
    assert_match(/line 1, columns \d+ and \d+/, message)
  end

  def test_unparseable_text_raises
    assert_raises(Psych::SyntaxError) { ConfigContract::ParseRules.violations("a: [unclosed\n") }
  end
end

class RepoRelativeTest < Minitest::Test
  def rel(path)
    ConfigContract.repo_relative?(path)
  end

  def outside(path)
    ConfigContract.outside_repo?(path)
  end

  def test_plain_relative_paths_are_repo_relative
    ['state/index.md', './index.md', 'a/b/../c.md', 'index.md'].each do |path|
      assert rel(path), "expected repo-relative for #{path.inspect}"
      refute outside(path), "expected not outside-repo for #{path.inspect}"
    end
  end

  def test_absolute_and_home_and_uri_are_not_repo_relative
    ['/srv/steward/index.md', '~/index.md', 'https://example.com/x', 'file:///etc/passwd'].each do |path|
      refute rel(path), "expected not repo-relative for #{path.inspect}"
      assert outside(path), "expected outside-repo for #{path.inspect}"
    end
  end

  def test_dotdot_escape_is_not_repo_relative
    ['../public-site/vulns.md', 'state/../../outside.md'].each do |path|
      refute rel(path), "expected not repo-relative for #{path.inspect}"
      assert outside(path), "expected outside-repo for #{path.inspect}"
    end
  end

  def test_resolving_back_to_the_repo_root_is_not_strictly_inside
    refute rel('state/../') # depth 0 — the root itself, not a file inside
    assert outside('state/../')
  end

  # Regression: a backslash-rooted or UNC path must be classified outside the
  # repo, the same as its forward-slash form. Before separator normalization ran
  # first, these slipped through as repo-relative and were omitted from the
  # unverifiable warning — the double-suppression the traversal fix closed.
  def test_backslash_rooted_and_unc_paths_are_not_repo_relative
    [
      ['\\srv\\steward\\index.md', 'backslash-rooted path escapes'],
      ['\\\\host\\share\\index.md', 'UNC path is outside the repo'],
      ['..\\public\\x.md', 'backslash traversal escapes'],
      ['state\\..\\..\\x', 'mixed-separator traversal escapes']
    ].each do |path, msg|
      refute rel(path), msg
      assert outside(path), msg
    end
  end

  def test_drive_qualified_paths_are_not_repo_relative
    [
      ['C:\\steward\\index.md', nil],
      ['C:/steward/index.md', nil],
      ['C:outside\\index.md', 'drive-relative path is outside too']
    ].each do |path, msg|
      refute rel(path), msg
      assert outside(path), msg
    end
  end

  def test_whitespace_or_invisible_prefixed_outside_paths_fail_closed_both_ways
    [
      ' /srv/steward/index.md',
      "\u00A0/srv/steward/index.md",
      "\u200B/srv/steward/index.md",
      "\uFEFF/srv/steward/index.md",
      ' ~/index.md',
      "\u200B~/index.md",
      ' C:\\steward\\index.md',
      "\u200BC:/steward/index.md",
      ' \\\\host\\share\\index.md',
      ' ../public-site/vulns.md',
      "\u200B../public-site/vulns.md",
      "a/..\u200B/../escape",
      'a/.. /../escape',
      'state/.. /../index.md',
      "http:\u200B//example.com/x"
    ].each do |path|
      assert rel(path), "expected repo-relative (raw) for #{path.inspect}"
      assert outside(path), "expected outside-repo (stripped) for #{path.inspect}"
    end
  end

  def test_whitespace_or_invisible_padded_relative_paths_stay_repo_relative
    [' state/index.md ', "\u200Bstate/index.md", 'state/my dir/index.md'].each do |path|
      assert rel(path), "expected repo-relative for #{path.inspect}"
      refute outside(path), "expected not outside-repo for #{path.inspect}"
    end
  end

  def test_invisible_only_paths_are_not_repo_relative
    ["\u200B", "\uFEFF", " \u00A0\u200B\t", '', nil].each do |path|
      refute rel(path), "expected blank path not repo-relative for #{path.inspect}"
      refute outside(path), "expected blank path not outside-repo for #{path.inspect}"
    end
  end
end


class ShapeTest < Minitest::Test
  TEMPLATE = {
    'project' => { 'name' => '', 'repo' => '' },
    'issue_capture' => { 'enabled' => false, 'sources' => [] },
    'scheduled_jobs' => {
      'jobs' => [
        { 'name' => 'a', 'every' => '1h', 'enabled' => false },
        { 'name' => 'b', 'cron' => '30 8 * * *', 'enabled' => false }
      ]
    }
  }.freeze

  def rules(violations)
    violations.map(&:rule)
  end

  def check(config)
    ConfigContract.check(config: config, template: TEMPLATE)
  end

  def test_matching_shape_reports_no_shape_violations
    refute_includes rules(check(TEMPLATE)), :unknown_key
    refute_includes rules(check(TEMPLATE)), :missing_key
  end

  def test_unknown_key_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['issue_captures'] = { 'enabled' => true }
    v = check(cfg).find { |x| x.rule == :unknown_key }
    assert_equal :error, v.severity
    assert_equal 'issue_captures.enabled', v.key
  end

  def test_missing_key_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['project'].delete('name')
    v = check(cfg).find { |x| x.rule == :missing_key }
    assert_equal :error, v.severity
    assert_equal 'project.name', v.key
  end

  def test_unknown_key_where_the_template_nests_a_mapping_says_so
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['issue_capture'] = 'skip'
    v = check(cfg).find { |x| x.rule == :unknown_key }
    assert_equal :error, v.severity
    assert_equal 'issue_capture', v.key
    assert_match(/nests keys under this one — expected a mapping, not a scalar/, v.message)
  end

  def test_populated_list_satisfies_an_empty_template_list
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['issue_capture']['sources'] = %w[email webform]
    assert_empty check(cfg).select { |x| %i[unknown_key missing_key].include?(x.rule) }
  end

  def test_job_with_neither_every_nor_cron_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'][0].delete('every')
    v = check(cfg).find { |x| x.rule == :job_schedule_alternation }
    assert_equal :error, v.severity
    assert_match(/exactly one/, v.message)
  end

  def test_job_with_both_every_and_cron_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'][0]['cron'] = '0 * * * *'
    assert_includes rules(check(cfg)), :job_schedule_alternation
  end

  def test_job_with_a_blank_schedule_value_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'][0]['every'] = ''
    v = check(cfg).find { |x| x.rule == :job_schedule_blank }
    assert_equal :error, v.severity
    assert_match(/not a schedule/, v.message)
  end

  def test_job_with_a_null_cron_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'][1].delete('cron')
    cfg['scheduled_jobs']['jobs'][1]['cron'] = nil
    assert_includes rules(check(cfg)), :job_schedule_blank
  end

  def test_job_with_an_nbsp_only_schedule_is_an_error
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'][0]['every'] = "\u00A0"
    assert_includes rules(check(cfg)), :job_schedule_blank
  end

  def test_job_with_a_non_string_schedule_is_an_error_and_reports_the_value
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'][0]['every'] = 3600
    v = check(cfg).find { |x| x.rule == :job_schedule_blank }
    assert_equal :error, v.severity
    assert_match(/non-blank string/, v.message)
    assert_match(/3600/, v.message)
  end

  def test_missing_cron_on_a_job_is_not_a_missing_key
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'] = [{ 'name' => 'a', 'every' => '1h', 'enabled' => false }]
    assert_empty check(cfg).select { |x| x.rule == :missing_key }
  end

  def test_empty_config_list_satisfies_a_populated_template_list
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs']['jobs'] = []
    assert_empty check(cfg).select { |x| %i[unknown_key missing_key].include?(x.rule) }
  end

  def test_empty_config_hash_satisfies_a_populated_template_subtree
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs'] = {}
    assert_empty check(cfg).select { |x| %i[unknown_key missing_key].include?(x.rule) }
  end

  def test_nil_ancestor_does_not_suppress_missing_keys
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs'] = nil
    assert_includes rules(check(cfg)), :missing_key,
                    'a nil ancestor is not an empty collection — suppressing here would be fail-open'
  end

  def test_scalar_ancestor_does_not_suppress_missing_keys
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['scheduled_jobs'] = 'yes'
    assert_includes rules(check(cfg)), :missing_key
  end

  def test_non_mapping_document_is_an_error
    v = ConfigContract.check(config: [], template: TEMPLATE)
    assert_equal :error, v.find { |x| x.rule == :not_a_mapping }.severity
    assert_includes v.map(&:rule), :phases_skipped,
                    'a suppressing error must always announce the suppression'
  end

  def test_shape_error_suppresses_later_phases
    cfg = Marshal.load(Marshal.dump(TEMPLATE))
    cfg['bogus'] = 1
    v = check(cfg)
    assert_includes rules(v), :unknown_key
    assert_includes rules(v), :phases_skipped
  end
end

# --- Phase 2: types ---
class ExtensionsTest < Minitest::Test
  TEMPLATE_PATH = File.expand_path('../setup/config.template.yaml', __dir__)

  def template
    ConfigContract::Extract.load(TEMPLATE_PATH)
  end

  def green
    ConfigContract::Extract.load(File.join(FIXTURE_ROOT, 'green-enabled.yaml'))
  end

  def errors_for(extra)
    ConfigContract.check(config: green.merge(extra), template: template)
                  .select { |v| v.severity == :error }
  end

  def test_green_fixture_alone_is_clean
    assert_empty errors_for({})
  end

  def test_nested_mapping_is_accepted
    assert_empty errors_for('extensions' => { 'foo' => { 'bar' => 1 } })
  end

  def test_null_and_empty_mapping_are_accepted
    assert_empty errors_for('extensions' => nil)
    assert_empty errors_for('extensions' => {})
  end

  def test_scalar_is_a_type_error_not_an_unknown_key
    [5, [], ['a']].each do |value|
      errs = errors_for('extensions' => value)
      assert(errs.any? { |v| v.rule == :type_mapping && v.key == 'extensions' }, "#{value.inspect}: #{errs.inspect}")
      refute(errs.any? { |v| v.rule == :unknown_key }, "#{value.inspect}: #{errs.inspect}")
    end
  end

  def test_a_wrong_shape_never_prints_the_value
    ['s3cret', ['s3cret'], [{ 'token' => 's3cret' }]].each do |value|
      lines = errors_for('extensions' => value).map(&:to_line)
      assert(lines.any? { |l| l.include?("got #{value.class}") }, lines.inspect)
      refute(lines.any? { |l| l.include?('s3cret') }, lines.inspect)
    end
  end

  def test_typos_stay_unknown_keys
    assert_includes errors_for('extension' => { 'a' => 1 }).map(&:rule), :unknown_key
    assert_includes errors_for('extensionsx' => { 'a' => 1 }).map(&:rule), :unknown_key
  end

  # A gate-shaped key under extensions must not reach any rule: the same
  # violations come back with and without it.
  def test_band_shaped_contents_change_no_rule_outcome
    mimic = { 'autonomy' => { 'pr_merge' => 'A' }, 'not_applicable' => ['trust'],
              'secrets' => { 'execute_contributor_code' => true } }
    plain = ConfigContract.check(config: green, template: template).map(&:to_line)
    with = ConfigContract.check(config: green.merge('extensions' => mimic), template: template).map(&:to_line)
    assert_equal plain, with
  end

  def test_a_literal_dotted_top_level_key_stays_unknown
    assert_includes errors_for('extensions.foo' => 1).map(&:rule), :unknown_key
    assert_includes errors_for('extensions[0]' => { 'a' => 1 }).map(&:rule), :unknown_key
  end

  # An empty or null top-level key must not alias the top level: its
  # `extensions` child is a nested key, not the reserved one.
  def test_empty_or_null_top_level_key_does_not_reach_the_reserved_key
    [{ '' => { 'extensions' => { 'a' => 1 } } },
     { nil => { 'extensions' => { 'a' => 1 } } }].each do |extra|
      assert_includes errors_for(extra).map(&:rule), :unknown_key, extra.inspect
    end
  end

  def test_parse_rules_still_apply_inside_extensions
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'config.yaml')
      File.write(path, File.read(File.join(FIXTURE_ROOT, 'green-enabled.yaml')) +
                       "extensions:\n  foo: 1\n  foo: 2\n")
      rules = ConfigContract.check_file(path, template: template).map(&:rule)
      assert_includes rules, :duplicate_key
    end
  end
end

class TypeTest < Minitest::Test
  def base
    {
      'repositories' => [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }],
      'community' => { 'chat' => { 'monitor' => false, 'platform' => '', 'capture_reaction' => '' },
                       'mentions_sweep' => { 'enabled' => false, 'disambiguate_against' => '' } },
      'issue_capture' => {
        'enabled' => false, 'capture_marker' => '', 'queue_path' => '',
        'ledger_path' => '', 'checkpoint_path' => '',
        'max_per_run' => 10, 'max_public_files_per_run' => 0
      },
      'security' => { 'security_contact' => '', 'security_sensitive_surfaces' => [] },
      'secrets' => { 'execute_contributor_code' => false, 'sandbox_available' => false },
      'autonomy' => { 'announcements' => 'C', 'pr_merge' => 'B' },
      'scheduled_jobs' => {
        'jobs' => [{ 'name' => 'action-watchdog', 'every' => '6h', 'enabled' => false, 'agent' => false }],
        'outputs' => { 'index_path' => '', 'digest_to' => '', 'alarms_to' => '' }
      }
    }
  end

  def check(config)
    ConfigContract.check(config: config, template: base)
  end

  def find(config, rule)
    check(config).find { |x| x.rule == rule }
  end

  def test_string_false_is_not_a_boolean
    cfg = base
    cfg['issue_capture']['enabled'] = 'false'
    v = find(cfg, :type_boolean)
    assert_equal :error, v.severity
    assert_equal 'issue_capture.enabled', v.key
    assert_match(/String/, v.message)
  end

  def test_string_true_sweep_flag_is_not_a_boolean
    cfg = base
    cfg['community']['mentions_sweep']['enabled'] = 'true'
    assert_equal 'community.mentions_sweep.enabled', find(cfg, :type_boolean)&.key
  end

  def test_real_boolean_passes
    assert_nil find(base, :type_boolean)
  end

  def test_integer_where_a_string_belongs_is_an_error
    cfg = base
    cfg['scheduled_jobs']['outputs']['alarms_to'] = 42
    assert_equal 'scheduled_jobs.outputs.alarms_to', find(cfg, :type_string).key
  end

  def test_blank_string_is_a_valid_string
    assert_nil find(base, :type_string)
  end

  def test_negative_bound_is_an_error
    cfg = base
    cfg['issue_capture']['max_per_run'] = -1
    assert_equal 'issue_capture.max_per_run', find(cfg, :type_non_negative_integer).key
  end

  def test_misspelled_visibility_is_an_error
    cfg = base
    cfg['repositories'][0]['visibility'] = 'publik'
    v = find(cfg, :type_enum)
    assert_equal 'repositories[0].visibility', v.key
    assert_match(/public/, v.message)
  end

  def test_host_closes_on_merge_must_be_a_boolean
    ['false', nil, 0].each do |value|
      cfg = base
      cfg['repositories'][0]['host_closes_on_merge'] = value
      v = find(cfg, :type_boolean)
      assert v, value.inspect
      assert_equal 'repositories[0].host_closes_on_merge', v.key
    end
  end

  # The shape phase merges list entries, so only this rule sees a second
  # repository that leaves the key out.
  def test_every_repository_declares_host_closing
    cfg = base
    cfg['repositories'] << { 'visibility' => 'public' }
    assert_equal 'repositories[1].host_closes_on_merge', find(cfg, :type_boolean)&.key
  end

  def test_maintainers_must_be_a_list_of_non_blank_handles
    [nil, 'nesquena', [''], ['  '], [1], [nil], { 'a' => 'b' }].each do |value|
      cfg = base
      cfg['repositories'][0]['maintainers'] = value
      v = find(cfg, :type_string_array)
      assert v, value.inspect
      assert_equal 'repositories[0].maintainers', v.key
    end
  end

  def test_maintainers_may_be_empty_or_list_handles
    [[], ['nesquena'], %w[nesquena nesquena-hermes]].each do |value|
      cfg = base
      cfg['repositories'][0]['maintainers'] = value
      assert_nil find(cfg, :type_string_array), value.inspect
    end
  end

  # As with host_closes_on_merge, the shape phase merges list entries, so only
  # this rule sees a second repository that leaves the key out.
  def test_every_repository_declares_maintainers
    cfg = base
    cfg['repositories'] << { 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false }
    assert_equal 'repositories[1].maintainers', find(cfg, :type_string_array)&.key
  end

  def test_non_boolean_job_enabled_is_an_error
    cfg = base
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = 'yes'
    assert_equal 'scheduled_jobs.jobs[0].enabled', find(cfg, :type_boolean).key
  end

  # enabled_job_needs_skill fires only on a literal true, so every job's
  # `agent` must be a real boolean: a quoted "true", a 1, a null or a missing
  # key would otherwise let a model job with no skill run unbounded.
  def test_non_boolean_or_missing_job_agent_is_an_error
    ['true', 1, nil, :missing].each do |value|
      cfg = base
      job = cfg['scheduled_jobs']['jobs'][0]
      # A second job carries the key, which satisfies the template shape the
      # way a real config does; a lone job without it is a missing_key error.
      cfg['scheduled_jobs']['jobs'] << job.merge('name' => 'label-sync')
      value == :missing ? job.delete('agent') : job['agent'] = value
      v = find(cfg, :type_boolean)
      refute_nil v, "agent #{value.inspect} passed the type phase"
      assert_equal 'scheduled_jobs.jobs[0].agent', v.key
    end
  end

  def test_security_sensitive_surfaces_must_be_an_array_of_strings
    cfg = base
    cfg['security'] = { 'security_contact' => '', 'security_sensitive_surfaces' => { 'auth' => true } }
    v = find(cfg, :type_string_array)
    assert_equal :error, v.severity
    assert_equal 'security.security_sensitive_surfaces', v.key
  end

  def test_security_sensitive_surfaces_rejects_a_blank_or_mixed_element
    cfg = base
    cfg['security'] = { 'security_contact' => '', 'security_sensitive_surfaces' => ['auth', '', 3] }
    assert_equal :error, find(cfg, :type_string_array).severity
  end

  def test_security_sensitive_surfaces_empty_array_is_fine
    cfg = base
    cfg['security'] = { 'security_contact' => '', 'security_sensitive_surfaces' => [] }
    assert_nil find(cfg, :type_string_array)
  end

  def test_security_sensitive_surfaces_good_array_is_fine
    cfg = base
    cfg['security'] = { 'security_contact' => '', 'security_sensitive_surfaces' => %w[auth payments] }
    assert_nil find(cfg, :type_string_array)
  end

  def test_security_sensitive_surfaces_present_null_fails_closed
    # A present-but-null security contract must not pass silently, exactly like
    # every other present-null invariant key. (Absent is a phase-1 missing_key.)
    cfg = base
    cfg['security'] = { 'security_contact' => '', 'security_sensitive_surfaces' => nil }
    assert_equal :error, find(cfg, :type_string_array).severity
  end

  def test_security_sensitive_surfaces_nbsp_only_element_is_blank
    cfg = base
    cfg['security'] = { 'security_contact' => '',
                        'security_sensitive_surfaces' => ["auth", "\u00A0"] }
    assert_equal :error, find(cfg, :type_string_array).severity
  end

  def test_type_error_suppresses_later_phases
    cfg = base
    cfg['issue_capture']['enabled'] = 'false'
    assert_includes check(cfg).map(&:rule), :phases_skipped
  end

  def test_non_hash_list_elements_are_skipped_not_crashed
    cfg = base
    cfg['scheduled_jobs']['jobs'] << 'also-not-a-hash'

    assert_equal [], ConfigContract.job_schedule_violations(cfg)
    assert_equal [], ConfigContract.job_type_violations(cfg)
  end

  # Every repository declares host closing, so an entry that isn't a mapping is
  # an error rather than skipped, and so is a repositories value that isn't a list.
  def test_a_repository_that_is_not_a_mapping_is_an_error
    cfg = base
    cfg['repositories'] << []
    v = find(cfg, :type_mapping)
    assert v
    assert_equal 'repositories[1]', v.key
  end

  def test_repositories_that_are_not_a_list_are_an_error
    cfg = base
    cfg['repositories'] = {}
    assert_equal 'repositories', find(cfg, :type_list)&.key
  end

  # A string or null where the template nests a mapping fails the shape phase first.
  def test_a_string_or_null_repository_list_or_entry_fails_the_lint_too
    [->(c) { c['repositories'] = 'github.com' }, ->(c) { c['repositories'] = nil },
     ->(c) { c['repositories'] << 'not-a-hash' }, ->(c) { c['repositories'] << nil },
     ->(c) { c['repositories'] << 3 }].each do |edit|
      cfg = base
      edit.call(cfg)
      refute_empty check(cfg).select { |x| x.severity == :error }
    end
  end

  def test_an_empty_repository_list_is_still_allowed
    cfg = base
    cfg['repositories'] = []
    assert_nil find(cfg, :type_list)
  end

  def test_a_repository_host_must_be_a_bare_host_name
    ['', '  ', nil, 42, 'https://github.com', 'github.com/owner/repo', 'git@github.com', 'github.com:x',
     'github .com'].each do |host|
      cfg = base
      cfg['repositories'][0]['host'] = host
      v = find(cfg, :type_host)
      assert v, host.inspect
      assert_equal 'repositories[0].host', v.key
    end
  end

  def test_host_spellings_and_a_port_are_bare_host_names
    ['github.com', ' GitHub.com ', 'github.com.', 'git.example.com:8443', 'localhost'].each do |host|
      cfg = base
      cfg['repositories'][0]['host'] = host
      assert_nil find(cfg, :type_host), host.inspect
    end
  end

  def test_every_repository_names_a_host
    cfg = base
    cfg['repositories'] << { 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }
    assert_equal 'repositories[1].host', find(cfg, :type_host)&.key
  end
end

# --- Phase 3: semantic invariants ---
class SemanticTest < Minitest::Test
  # A minimal, fully-enabled, correctly-configured config. Every semantic rule
  # is satisfied here, so each test below breaks exactly one thing.
  def base
    {
      'repositories' => [{ 'host' => 'github.com', 'visibility' => 'private', 'host_closes_on_merge' => false, 'maintainers' => [] }],
      'community' => { 'chat' => { 'monitor' => true, 'platform' => 'discord',
                                   'capture_reaction' => 'white_check_mark' },
                       'mentions_sweep' => { 'enabled' => false, 'disambiguate_against' => '' } },
      'issue_capture' => {
        'enabled' => true, 'capture_marker' => 'steward-captured',
        'queue_path' => '/srv/steward/queue.md', 'ledger_path' => '/srv/steward/ledger.md',
        'checkpoint_path' => '/srv/steward/checkpoint.md',
        'max_per_run' => 10, 'max_public_files_per_run' => 0
      },
      'security' => { 'security_contact' => 'github-advisory',
                      'security_sensitive_surfaces' => ['auth'] },
      'secrets' => { 'execute_contributor_code' => false, 'sandbox_available' => false },
      'autonomy' => { 'announcements' => 'C', 'pr_merge' => 'B' },
      'scheduled_jobs' => {
        'jobs' => [{ 'name' => 'action-watchdog', 'every' => '6h', 'enabled' => true, 'agent' => false }],
        'outputs' => { 'index_path' => '/srv/steward/index.md', 'digest_to' => '',
                       'alarms_to' => 'ops@example.com' }
      }
    }
  end

  def check(config)
    ConfigContract.check(config: config, template: base)
  end

  def rule(config, sym)
    check(config).find { |x| x.rule == sym }
  end

  def errors(config)
    check(config).select { |x| x.severity == :error }
  end

  def test_the_fully_enabled_base_has_no_errors
    assert_empty errors(base).map(&:rule)
  end

  # base with the watchdog plus `jobs`. Every job carries `agent`: base is also
  # the template here, so a job without it would not match the template's shape.
  def with_jobs(*jobs)
    cfg = base
    cfg['scheduled_jobs']['jobs'] += jobs
    cfg
  end

  def announce_at(band)
    cfg = base
    cfg['autonomy']['announcements'] = band
    cfg
  end

  def test_announcements_at_band_a_are_refused
    assert_equal :error, rule(announce_at('A'), :announcements_band_c).severity
  end

  def test_announcements_near_misses_of_a_are_refused
    ['a', 'A ', "\u200BA"].each { |band| assert rule(announce_at(band), :announcements_band_c), band.inspect }
  end

  def test_announcements_at_band_b_are_refused
    assert rule(announce_at('B'), :announcements_band_c)
  end

  def test_a_near_miss_of_c_passes
    assert_nil rule(announce_at('c '), :announcements_band_c)
  end

  def test_a_non_string_announcements_band_is_an_error_not_a_crash
    [nil, 3, true].each { |band| assert rule(announce_at(band), :announcements_band_c), band.inspect }
  end

  def test_an_autonomy_list_is_an_error_not_a_crash
    cfg = base
    cfg['autonomy'] = []
    assert rule(cfg, :announcements_band_c)
  end

  def merge_at(band)
    cfg = base
    cfg['autonomy']['pr_merge'] = band
    cfg
  end

  def test_merges_at_band_a_are_refused
    assert_equal :error, rule(merge_at('A'), :pr_merge_band_b).severity
  end

  def test_merge_near_misses_of_a_are_refused
    ['a', 'A ', "\u200BA"].each { |band| assert rule(merge_at(band), :pr_merge_band_b), band.inspect }
  end

  def test_merges_at_band_b_or_c_pass
    ['B', 'b ', 'C', 'c'].each { |band| assert_nil rule(merge_at(band), :pr_merge_band_b), band.inspect }
  end

  def test_a_non_string_merge_band_is_an_error_not_a_crash
    [nil, 3, true].each { |band| assert rule(merge_at(band), :pr_merge_band_b), band.inspect }
  end

  def test_the_announcements_band_holds_with_the_job_disabled
    cfg = announce_at('A')
    cfg['scheduled_jobs']['jobs'] << { 'name' => 'announcements', 'every' => '8h', 'enabled' => false, 'agent' => false }
    assert rule(cfg, :announcements_band_c)
  end

  def model_job(name, enabled: true)
    { 'name' => name, 'every' => '4h', 'enabled' => enabled, 'agent' => true }
  end

  def test_a_model_on_a_no_model_job_is_refused
    %w[issue-autoclose label-sync announcements].each do |name|
      assert_equal :error, rule(with_jobs(model_job(name)), :no_model_job).severity, name
    end
  end

  def test_a_near_miss_of_a_no_model_job_name_is_refused
    assert rule(with_jobs(model_job('Issue_Autoclose')), :no_model_job)
  end

  def test_a_disabled_no_model_job_with_a_model_flag_passes
    assert_nil rule(with_jobs(model_job('announcements', enabled: false)), :no_model_job)
  end

  def test_issue_capture_and_the_watchdog_are_not_no_model_jobs
    assert_nil rule(with_jobs(model_job('issue-capture')), :no_model_job)
    cfg = base
    cfg['scheduled_jobs']['jobs'][0]['agent'] = true
    assert_nil rule(cfg, :no_model_job)
  end

  # base plus a release model and repositories on `hosts`. The config is its own
  # template here: base declares neither project nor host.
  def closing(closes, hosts: ['github.com'], style: 'tag-per-release')
    cfg = base
    cfg['project'] = { 'release_model' => { 'style' => style } }
    cfg['repositories'] = hosts.map do |h|
      { 'host' => h, 'visibility' => 'private', 'host_closes_on_merge' => closes, 'maintainers' => [] }
    end
    ConfigContract.check(config: cfg, template: cfg).select { |x| x.rule == :host_closing_off }
  end

  def test_host_closing_on_at_github_is_refused_for_a_tagged_release
    v = closing(true).first
    assert_equal :error, v.severity
    assert_equal 'repositories[0].host_closes_on_merge', v.key
  end

  def test_gitlab_and_spellings_of_a_switch_host_are_refused
    ['gitlab.com', 'GitHub.com', ' github.com ', "\u200Bgithub.com", "git\u200Bhub.com",
     'www.github.com', 'github.com.', 'github.com:443', 'WWW.GitHub.com.:443'].each do |h|
      refute_empty closing(true, hosts: [h]), h.inspect
    end
  end

  # A URL never reaches this rule: the type phase refuses it, so the lint still fails.
  def test_a_url_spelling_of_github_fails_the_type_phase
    cfg = base
    cfg['project'] = { 'release_model' => { 'style' => 'tag-per-release' } }
    cfg['repositories'] = [{ 'host' => 'https://github.com:443', 'visibility' => 'private',
                             'host_closes_on_merge' => true, 'maintainers' => [] }]
    rules = ConfigContract.check(config: cfg, template: cfg).map(&:rule)
    assert_includes rules, :type_host
  end

  def test_host_closing_off_passes
    assert_empty closing(false)
  end

  def test_a_continuous_release_may_leave_host_closing_on
    ['continuous', ' Continuous'].each { |s| assert_empty closing(true, style: s), s.inspect }
  end

  def test_any_release_model_but_continuous_counts_as_tagged
    ['other', '', 'tag_per_release', nil, 3, 'continous', 'continuous-deploy', 'cont'].each do |s|
      refute_empty closing(true, style: s), s.inspect
    end
  end

  def test_a_host_without_a_per_repository_switch_may_declare_closing_on
    ['codeberg.org', 'git.example.com', 'github.company.com'].each do |h|
      assert_empty closing(true, hosts: [h]), h.inspect
    end
  end

  def test_each_repository_is_checked
    v = closing(true, hosts: ['codeberg.org', 'gitlab.com'])
    assert_equal ['repositories[1].host_closes_on_merge'], v.map(&:key)
  end

  def test_a_project_list_is_an_error_not_a_crash
    cfg = base
    cfg['project'] = []
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'private', 'host_closes_on_merge' => true, 'maintainers' => [] }]
    refute_empty ConfigContract.check(config: cfg, template: cfg).select { |x| x.rule == :host_closing_off }
  end

  # Closing declared off with the watchdog on or off: the warning for nothing checking it.
  def unwatched(closes: false, hosts: ['github.com'], style: 'tag-per-release', watchdog: false)
    cfg = base
    cfg['project'] = { 'release_model' => { 'style' => style } }
    cfg['repositories'] = hosts.map do |h|
      { 'host' => h, 'visibility' => 'private', 'host_closes_on_merge' => closes, 'maintainers' => [] }
    end
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = watchdog
    cfg['issue_capture']['capture_marker'] = ''
    cfg['community']['chat']['capture_reaction'] = ''
    cfg['community']['chat']['monitor'] = false
    ConfigContract.check(config: cfg, template: cfg).select { |x| x.rule == :host_closing_unwatched }
  end

  def test_closing_off_with_no_watchdog_warns
    v = unwatched
    assert_equal 1, v.size
    assert_equal :warning, v.first.severity
    assert_equal 'repositories', v.first.key
    assert_includes v.first.message, 'repositories[0] (github.com)'
  end

  # The setup interview cites this warning by rule name, so the printed line must carry it.
  def test_the_printed_line_names_the_rule
    assert_match(/ \[host_closing_unwatched\]\z/, unwatched.first.to_line)
  end

  def test_the_warning_names_every_unwatched_repository_once
    v = unwatched(hosts: ['GitLab.com:443', 'codeberg.org', 'github.com'])
    assert_equal 1, v.size
    assert_includes v.first.message, 'repositories[0] (gitlab.com)'
    assert_includes v.first.message, 'repositories[2] (github.com)'
    refute_includes v.first.message, 'codeberg.org'
  end

  def test_closing_off_with_the_watchdog_does_not_warn
    assert_empty unwatched(watchdog: true)
  end

  def test_a_continuous_release_does_not_warn
    assert_empty unwatched(style: 'continuous')
  end

  def test_a_tagged_release_with_any_other_style_still_warns
    ['other', nil, 'continous'].each { |s| refute_empty unwatched(style: s), s.inspect }
  end

  def test_a_host_without_the_switch_does_not_warn
    assert_empty unwatched(hosts: ['codeberg.org', 'git.example.com'])
  end

  # `true` on a switch host is host_closing_off's error, not this warning.
  def test_closing_on_does_not_warn
    assert_empty unwatched(closes: true)
    assert_empty unwatched(closes: true, hosts: ['codeberg.org'])
  end

  def autoclosing(watchdog_enabled: true, name: 'issue-autoclose', enabled: true)
    cfg = with_jobs({ 'name' => name, 'every' => '4h', 'enabled' => enabled, 'agent' => false })
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = watchdog_enabled
    cfg['issue_capture']['capture_marker'] = ''
    cfg['community']['chat']['capture_reaction'] = ''
    cfg['community']['chat']['monitor'] = false
    rule(cfg, :autoclose_needs_watchdog)
  end

  def test_issue_autoclose_without_the_watchdog_is_refused
    v = autoclosing(watchdog_enabled: false)
    assert_equal :error, v.severity
    assert_equal 'scheduled_jobs.jobs[1]', v.key
  end

  def test_issue_autoclose_with_the_watchdog_passes
    assert_nil autoclosing
  end

  def test_a_near_miss_job_name_is_still_issue_autoclose
    refute_nil autoclosing(watchdog_enabled: false, name: 'Issue_Autoclose ')
  end

  def test_a_disabled_issue_autoclose_needs_no_watchdog
    assert_nil autoclosing(watchdog_enabled: false, enabled: false)
  end

  # issue-autoclose enabled (base's watchdog is on), with these repositories.
  def inert(repos, enabled: true, style: 'tag-per-release')
    cfg = with_jobs({ 'name' => 'Issue_Autoclose', 'every' => '4h', 'enabled' => enabled, 'agent' => false })
    cfg['project'] = { 'release_model' => { 'style' => style } }
    cfg['repositories'] = repos.map do |host, closes|
      { 'host' => host, 'visibility' => 'private', 'host_closes_on_merge' => closes, 'maintainers' => [] }
    end
    ConfigContract.check(config: cfg, template: cfg).select { |x| x.rule == :autoclose_inert }
  end

  def test_issue_autoclose_with_no_github_repository_warns
    v = inert([['gitlab.com', false], ['codeberg.org', false]])
    assert_equal 1, v.size
    assert_equal :warning, v.first.severity
  end

  def test_issue_autoclose_with_a_github_repository_does_not_warn
    assert_empty inert([['gitlab.com', false], ['WWW.GitHub.com:443', false]])
  end

  def test_a_disabled_issue_autoclose_does_not_warn
    assert_empty inert([['gitlab.com', false]], enabled: false)
  end

  def test_issue_autoclose_whose_only_github_repository_closes_at_merge_warns
    refute_empty inert([['github.com', true]], style: 'continuous')
  end

  # Capture off, announcements job on: the only thing that needs the index.
  def announcing_without_capture(index:, visibility: 'private')
    cfg = with_jobs({ 'name' => 'announcements', 'every' => '8h', 'enabled' => true, 'agent' => false })
    cfg['issue_capture']['enabled'] = false
    cfg['community']['chat']['monitor'] = false
    cfg['repositories'][0]['visibility'] = visibility
    cfg['scheduled_jobs']['outputs']['index_path'] = index
    cfg
  end

  def test_announcements_need_the_index_with_capture_off
    assert rule(announcing_without_capture(index: ''), :pull_index_required)
  end

  def test_the_index_error_names_announcements_with_capture_off
    message = rule(announcing_without_capture(index: ''), :pull_index_required).message
    refute_includes message, 'issue_capture'
    assert_includes message, 'announcements'
  end

  def test_the_announcements_index_must_not_be_public
    cfg = announcing_without_capture(index: 'index.md', visibility: 'public')
    assert rule(cfg, :index_not_public)
  end

  def test_capture_and_announcements_share_one_index_error
    cfg = with_jobs({ 'name' => 'announcements', 'every' => '8h', 'enabled' => true, 'agent' => false })
    cfg['scheduled_jobs']['outputs']['index_path'] = ''
    assert_equal 1, check(cfg).count { |x| x.rule == :pull_index_required }
  end

  def test_an_outside_repo_announcements_index_warns
    cfg = announcing_without_capture(index: '/srv/steward/index.md')
    assert_nil rule(cfg, :index_not_public)
    warnings = check(cfg).select { |x| x.severity == :warning }
    assert(warnings.any? { |x| x.message.include?('/srv/steward/index.md') })
  end

  # issue-autoclose routes a candidate that fails a gate to a human, through the index.
  def autoclosing_without_capture(index:, visibility: 'private', name: 'issue-autoclose')
    cfg = with_jobs({ 'name' => name, 'every' => '4h', 'enabled' => true, 'agent' => false })
    cfg['issue_capture']['enabled'] = false
    cfg['community']['chat']['monitor'] = false
    cfg['repositories'][0]['visibility'] = visibility
    cfg['scheduled_jobs']['outputs']['index_path'] = index
    cfg
  end

  def test_issue_autoclose_needs_the_index_with_capture_off
    message = rule(autoclosing_without_capture(index: ''), :pull_index_required).message
    assert_includes message, 'an enabled issue-autoclose job'
    refute_includes message, 'issue_capture'
  end

  def test_a_near_miss_autoclose_name_still_needs_the_index
    assert rule(autoclosing_without_capture(index: '', name: 'Issue_Autoclose '), :pull_index_required)
  end

  def test_the_autoclose_index_must_not_be_public
    v = rule(autoclosing_without_capture(index: 'index.md', visibility: 'public'), :index_not_public)
    assert_includes v.message, 'holds issues routed to a human'
  end

  def test_an_outside_repo_autoclose_index_warns
    cfg = autoclosing_without_capture(index: '/srv/steward/index.md')
    assert_nil rule(cfg, :index_not_public)
    warning = check(cfg).find { |x| x.severity == :warning && x.message.include?('/srv/steward/index.md') }
    refute_nil warning
    assert_includes warning.message, 'enabling issue-autoclose'
  end

  def test_no_index_rule_fires_with_capture_off_and_no_announcements_job
    cfg = base
    cfg['issue_capture']['enabled'] = false
    cfg['community']['chat']['monitor'] = false
    cfg['scheduled_jobs']['outputs']['index_path'] = ''
    assert_nil rule(cfg, :pull_index_required)
  end

  def test_two_jobs_with_one_normalized_name_are_refused
    cfg = with_jobs({ 'name' => 'nightly', 'every' => '1h', 'enabled' => false, 'agent' => false },
                    { 'name' => 'Nightly ', 'every' => '2h', 'enabled' => false, 'agent' => false })
    assert rule(cfg, :job_name_unique)
  end

  def test_an_enabled_model_job_with_no_skill_is_refused
    cfg = with_jobs({ 'name' => 'mentions_sweep', 'every' => '24h', 'enabled' => true, 'agent' => true })
    assert rule(cfg, :enabled_job_needs_skill)
  end

  def test_a_deterministic_job_with_no_skill_passes
    cfg = with_jobs({ 'name' => 'fleet-heartbeat', 'cron' => '30 8 * * *', 'enabled' => true, 'agent' => false })
    assert_nil rule(cfg, :enabled_job_needs_skill)
    assert_nil rule(cfg, :phases_skipped)
  end

  def test_a_disabled_or_custom_job_is_not_checked_for_a_skill
    disabled = with_jobs({ 'name' => 'mentions-sweep', 'every' => '24h', 'enabled' => false, 'agent' => true })
    custom = with_jobs({ 'name' => 'my-own-job', 'every' => '1h', 'enabled' => true, 'agent' => true })
    [disabled, custom].each do |cfg|
      assert_nil rule(cfg, :enabled_job_needs_skill)
      assert_nil rule(cfg, :phases_skipped)
    end
  end

  def test_an_invisible_format_character_does_not_hide_a_job_name
    ["issue-capture\u200B", "issue-\u200Bcapture"].each do |name|
      cfg = with_jobs({ 'name' => name, 'every' => '1h', 'enabled' => true, 'agent' => true })
      cfg['issue_capture']['enabled'] = false
      assert rule(cfg, :job_flag_agree), name.inspect
    end
  end

  def test_the_capture_job_on_with_capture_off_is_refused
    cfg = with_jobs({ 'name' => "Issue_Capture\u00A0", 'every' => '1h', 'enabled' => true, 'agent' => true })
    cfg['issue_capture']['enabled'] = false
    assert rule(cfg, :job_flag_agree)
  end

  def test_the_chat_job_on_with_monitoring_off_is_refused
    cfg = with_jobs({ 'name' => 'chat-monitor', 'every' => '1h', 'enabled' => true, 'agent' => false })
    cfg['community']['chat']['monitor'] = false
    assert rule(cfg, :job_flag_agree)
  end

  def test_the_flag_on_with_its_job_off_passes
    assert_nil rule(base, :job_flag_agree)
    assert_nil rule(base, :phases_skipped)
  end

  def test_enabled_capture_without_alarms_to_is_an_error
    cfg = base
    cfg['scheduled_jobs']['outputs']['alarms_to'] = ''
    assert_equal :error, rule(cfg, :alarms_to_required).severity
  end

  def test_whitespace_only_alarms_to_counts_as_blank
    cfg = base
    cfg['scheduled_jobs']['outputs']['alarms_to'] = '   '
    assert_equal :error, rule(cfg, :alarms_to_required).severity
  end

  def test_disabled_capture_needs_no_alarms_to
    cfg = base
    cfg['issue_capture']['enabled'] = false
    cfg['community']['chat']['monitor'] = false
    cfg['issue_capture']['capture_marker'] = ''
    cfg['scheduled_jobs']['outputs']['alarms_to'] = ''
    assert_nil rule(cfg, :alarms_to_required)
  end

  def test_enabled_capture_without_state_paths_is_an_error
    cfg = base
    cfg['issue_capture']['ledger_path'] = ''
    v = rule(cfg, :capture_state_paths_required)
    assert_equal :error, v.severity
    assert_match(/ledger_path/, v.message)
  end

  def test_repo_relative_state_path_in_a_public_repo_is_an_error
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['issue_capture']['ledger_path'] = 'state/ledger.md'
    v = rule(cfg, :state_paths_not_public)
    assert_equal :error, v.severity
    assert_match(/ledger_path/, v.message)
  end

  def test_enabled_capture_without_pull_index_is_an_error
    cfg = base
    cfg['scheduled_jobs']['outputs']['index_path'] = ''
    assert_equal :error, rule(cfg, :pull_index_required).severity
  end

  def test_repo_relative_index_in_a_public_repo_is_an_error
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    assert_equal :error, rule(cfg, :index_not_public).severity
  end

  def test_mixed_visibility_still_errors_fail_closed
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'private', 'host_closes_on_merge' => false, 'maintainers' => [] }, { 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    assert_equal :error, rule(cfg, :index_not_public).severity
  end

  def test_no_declared_repositories_is_unknown_visibility_fail_closed
    cfg = base
    cfg['repositories'] = []
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    assert_equal :error, rule(cfg, :index_not_public).severity
  end

  def test_repo_relative_index_in_a_private_repo_is_fine
    cfg = base
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    assert_nil rule(cfg, :index_not_public)
  end

  def test_repo_relative_state_path_in_a_private_repo_is_fine
    cfg = base
    cfg['issue_capture']['ledger_path'] = 'state/ledger.md'
    assert_nil rule(cfg, :state_paths_not_public)
  end

  def test_public_repo_index_with_capture_disabled_is_fine
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['issue_capture']['enabled'] = false
    cfg['community']['chat']['monitor'] = false
    cfg['issue_capture']['capture_marker'] = ''
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    assert_nil rule(cfg, :index_not_public)
  end

  def test_marker_without_enabled_watchdog_is_an_error
    cfg = base
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = false
    assert_equal :error, rule(cfg, :marker_needs_watchdog).severity
  end

  def test_marker_with_no_watchdog_job_at_all_is_an_error
    cfg = base
    cfg['scheduled_jobs']['jobs'] = [{ 'name' => 'label-sync', 'every' => '4h', 'enabled' => true, 'agent' => false }]
    assert_equal :error, rule(cfg, :marker_needs_watchdog).severity
  end

  def test_reaction_with_monitor_and_no_watchdog_is_an_error
    cfg = base
    cfg['issue_capture']['capture_marker'] = ''
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = false
    assert_equal :error, rule(cfg, :reaction_needs_watchdog).severity
  end

  def test_invisible_or_whitespace_marker_and_reaction_still_require_watchdog
    ["\u200B", "\uFEFF", ' ', "\u00A0"].each do |val|
      cfg = base
      cfg['scheduled_jobs']['jobs'][0]['enabled'] = false
      cfg['issue_capture']['capture_marker'] = val
      assert_equal :error, rule(cfg, :marker_needs_watchdog)&.severity, "marker=#{val.inspect}"

      cfg = base
      cfg['scheduled_jobs']['jobs'][0]['enabled'] = false
      cfg['issue_capture']['capture_marker'] = ''
      cfg['community']['chat']['capture_reaction'] = val
      assert_equal :error, rule(cfg, :reaction_needs_watchdog)&.severity, "reaction=#{val.inspect}"
    end

    cfg = base
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = false
    cfg['issue_capture']['capture_marker'] = ''
    cfg['community']['chat']['capture_reaction'] = ''
    assert_nil rule(cfg, :marker_needs_watchdog)
    assert_nil rule(cfg, :reaction_needs_watchdog)
  end

  def test_monitor_without_capture_core_is_an_error
    cfg = base
    cfg['issue_capture']['enabled'] = false
    assert_equal :error, rule(cfg, :chat_needs_capture_core).severity
  end

  def test_monitor_without_platform_is_an_error
    cfg = base
    cfg['community']['chat']['platform'] = ''
    assert_equal :error, rule(cfg, :chat_needs_platform).severity
    assert_nil rule(cfg, :phases_skipped),
              'phase 3 ran and found this fault — it must not also claim it never ran'
  end

  def test_public_filing_is_an_error_even_with_an_enabled_watchdog
    cfg = base
    cfg['issue_capture']['max_public_files_per_run'] = 3
    assert_equal :error, rule(cfg, :public_files_band_c).severity
  end

  def test_public_filing_without_a_watchdog_is_still_an_error
    cfg = base
    cfg['issue_capture']['capture_marker'] = ''
    cfg['community']['chat']['capture_reaction'] = ''
    cfg['issue_capture']['max_public_files_per_run'] = 1
    cfg['scheduled_jobs']['jobs'][0]['enabled'] = false
    assert_equal :error, rule(cfg, :public_files_band_c).severity
  end

  def test_zero_public_files_is_fine
    cfg = base
    cfg['issue_capture']['max_public_files_per_run'] = 0
    assert_nil rule(cfg, :public_files_band_c)
  end

  def test_contributor_code_without_sandbox_is_an_error
    cfg = base
    cfg['secrets']['execute_contributor_code'] = true
    assert_equal :error, rule(cfg, :sandbox_required).severity
  end

  def test_undecidable_destinations_warn_once_and_do_not_error
    cfg = base
    cfg['scheduled_jobs']['outputs']['digest_to'] = '#steward-digest'
    v = check(cfg)
    warnings = v.select { |x| x.rule == :destinations_unverifiable }
    assert_equal 1, warnings.size
    assert_equal :warning, warnings.first.severity
    assert_match(/index_path/, warnings.first.message)
    assert_match(/digest_to/, warnings.first.message)
    assert_empty v.select { |x| x.severity == :error }
  end

  def test_no_unverifiable_warning_when_capture_is_disabled
    cfg = base
    cfg['issue_capture']['enabled'] = false
    cfg['community']['chat']['monitor'] = false
    cfg['issue_capture']['capture_marker'] = ''
    assert_nil rule(cfg, :destinations_unverifiable)
  end

  # --- Fix: traversal is outside the repo, not repo-relative (privacy fail-open) ---
  def test_dotdot_escaped_index_is_not_repo_relative_and_warns
    cfg = base
    cfg['scheduled_jobs']['outputs']['index_path'] = '../public-site/vulns.md'
    # No index_not_public error even in an all-private declaration…
    assert_nil rule(cfg, :index_not_public)
    # …but it is routed to the unverifiable warning as outside-the-repo.
    w = rule(cfg, :destinations_unverifiable)
    refute_nil w
    assert_match(%r{index_path '\.\./public-site/vulns\.md'}, w.message)
  end

  def test_dotdot_escaped_index_in_a_public_repo_still_does_not_false_error
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['scheduled_jobs']['outputs']['index_path'] = '../elsewhere/index.md'
    # Outside the repo → undecidable, handled by the warning, not index_not_public.
    assert_nil rule(cfg, :index_not_public)
  end

  def test_plain_repo_relative_index_is_still_repo_relative
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    assert_equal :error, rule(cfg, :index_not_public).severity
  end

  # --- Fix: an enabled watchdog with a blank schedule provides no coverage ---
  # A blank schedule is itself a phase-1 error (job_schedule_blank), which
  # fail-closes phase 3. So the observable guarantee is: the config does NOT pass,
  # and the semantic watchdog rules never get a chance to be fooled into passing.
  def test_blank_scheduled_watchdog_fails_closed_before_semantics
    cfg = base
    cfg['scheduled_jobs']['jobs'][0]['every'] = ''
    r = check(cfg).map(&:rule)
    assert_includes r, :job_schedule_blank
    assert_includes r, :phases_skipped
  end

  # Direct proof at the helper level: a blank-scheduled watchdog is not counted
  # as coverage, so if phase 1 ever let it through, the marker rule would fire.
  def test_watchdog_enabled_ignores_a_blank_scheduled_watchdog
    cfg = base
    cfg['scheduled_jobs']['jobs'][0]['every'] = ''
    refute ConfigContract.watchdog_enabled?(cfg),
           'an unschedulable watchdog must not count as watchdog coverage'
  end

  # --- Fix: unverifiable warning is exhaustive (security_contact + absolute state) ---
  def test_non_sentinel_security_contact_appears_in_the_warning
    cfg = base
    cfg['security']['security_contact'] = '#security-team'
    w = rule(cfg, :destinations_unverifiable)
    refute_nil w
    assert_match(/security_contact '#security-team'/, w.message)
  end

  def test_github_advisory_sentinel_is_not_listed_as_unverifiable
    cfg = base
    # base already uses the sentinel; only the always-outside index should list.
    w = rule(cfg, :destinations_unverifiable)
    refute_nil w
    refute_match(/security_contact/, w.message)
  end

  def test_absolute_state_paths_appear_in_the_warning
    cfg = base
    w = rule(cfg, :destinations_unverifiable)
    refute_nil w
    assert_match(%r{issue_capture\.queue_path '/srv/steward/queue\.md'}, w.message)
  end

  # --- Fix: alarms_to must be an independent route ---
  def test_alarms_to_equal_to_index_path_is_not_independent
    cfg = base
    cfg['scheduled_jobs']['outputs']['alarms_to'] = cfg['scheduled_jobs']['outputs']['index_path']
    assert_equal :error, rule(cfg, :alarms_to_independent).severity
  end

  def test_alarms_to_equal_to_security_contact_is_not_independent
    cfg = base
    cfg['security']['security_contact'] = 'ops@example.com'
    cfg['scheduled_jobs']['outputs']['alarms_to'] = 'ops@example.com'
    assert_equal :error, rule(cfg, :alarms_to_independent).severity
  end

  def test_alarms_to_equal_to_a_state_path_is_not_independent
    cfg = base
    cfg['scheduled_jobs']['outputs']['alarms_to'] = cfg['issue_capture']['ledger_path']
    assert_equal :error, rule(cfg, :alarms_to_independent).severity
  end

  def test_alarms_to_nbsp_padded_duplicate_of_security_contact_is_not_independent
    # A Unicode-whitespace-padded duplicate must not dodge the independence rule
    # the way an ASCII String#strip comparison would let it (round-2 gate finding).
    cfg = base
    cfg['security']['security_contact'] = 'ops@example.com'
    cfg['scheduled_jobs']['outputs']['alarms_to'] = "\u00A0ops@example.com\u00A0"
    assert_equal :error, rule(cfg, :alarms_to_independent).severity
  end

  def test_invisible_format_only_strings_count_as_blank
    ["\u200B", "\uFEFF", " \u00A0\u200B\t"].each do |blank|
      assert ConfigContract.blank?(blank), blank.inspect

      cfg = base
      cfg['scheduled_jobs']['outputs']['alarms_to'] = blank
      assert_equal :error, rule(cfg, :alarms_to_required)&.severity, "alarms_to=#{blank.inspect}"

      cfg = base
      cfg['issue_capture']['queue_path'] = blank
      assert_equal :error, rule(cfg, :capture_state_paths_required)&.severity, "queue_path=#{blank.inspect}"

      cfg = base
      cfg['scheduled_jobs']['jobs'][0]['every'] = blank
      assert_equal :error, rule(cfg, :job_schedule_blank)&.severity, "every=#{blank.inspect}"

      cfg = base
      cfg['security']['security_sensitive_surfaces'] = ['auth', blank]
      assert_equal :error, rule(cfg, :type_string_array)&.severity, "surfaces=#{blank.inspect}"

      cfg = base
      cfg['repositories'][0]['maintainers'] = ['alice', blank]
      assert_equal :error, rule(cfg, :type_string_array)&.severity, "maintainers=#{blank.inspect}"

      tpl = ConfigContract::Extract.load(File.expand_path('../setup/config.template.yaml', __dir__))
      cfg = Marshal.load(Marshal.dump(tpl))
      cfg.delete('issue_capture')
      cfg['not_applicable'] = ['issue_capture']
      cfg['community']['chat']['monitor'] = false
      cfg['scheduled_jobs']['jobs'].each { |j| j['enabled'] = false if %w[issue-capture chat-monitor].include?(j['name']) }
      cfg['security']['security_contact'] = blank
      cfg['scheduled_jobs']['outputs']['alarms_to'] = blank
      v = ConfigContract.check(config: cfg, template: tpl).find { |x| x.rule == :not_applicable_divert }
      assert_equal :error, v&.severity, "not_applicable_divert=#{blank.inspect}"

      cfg = base
      cfg['community']['chat']['monitor'] = true
      cfg['community']['chat']['platform'] = blank
      assert_equal :error, rule(cfg, :chat_needs_platform)&.severity, "chat_needs_platform=#{blank.inspect}"

      cfg = base
      cfg['scheduled_jobs']['outputs']['index_path'] = blank
      assert_equal :error, rule(cfg, :pull_index_required)&.severity, "pull_index_required=#{blank.inspect}"
    end
    refute ConfigContract.blank?("a\u200Cb")
  end

  def test_invisible_only_divert_and_capture_destinations_still_appear_in_unverifiable_warning
    ["\u200B", "\uFEFF", ' '].each do |val|
      cfg = base
      outputs = cfg['scheduled_jobs']['outputs']
      outputs['alarms_to'] = val
      outputs['digest_to'] = val
      cfg['security']['security_contact'] = val

      divert = ConfigContract.unverifiable_divert_destinations(cfg, outputs)
      assert_equal 2, divert.size, "divert val=#{val.inspect} got #{divert.inspect}"
      assert divert.any? { |entry| entry.start_with?('alarms_to ') }, "alarms_to missing for #{val.inspect}"
      assert divert.any? { |entry| entry.start_with?('security_contact ') }, "security_contact missing for #{val.inspect}"

      cap = ConfigContract.unverifiable_capture_destinations(cfg, outputs)
      assert cap.any? { |entry| entry.start_with?('digest_to ') }, "digest_to missing for #{val.inspect}"
      assert cap.any? { |entry| entry.start_with?('alarms_to ') }, "alarms_to missing in capture for #{val.inspect}"
      assert cap.any? { |entry| entry.start_with?('security_contact ') }, "security_contact missing in capture for #{val.inspect}"
    end

    ['', nil].each do |empty|
      cfg = base
      outputs = cfg['scheduled_jobs']['outputs']
      outputs['alarms_to'] = empty
      outputs['digest_to'] = empty
      cfg['security']['security_contact'] = empty

      assert_empty ConfigContract.unverifiable_divert_destinations(cfg, outputs), "empty=#{empty.inspect}"
      cap = ConfigContract.unverifiable_capture_destinations(cfg, outputs)
      refute cap.any? { |entry| entry.start_with?('digest_to ', 'alarms_to ', 'security_contact ') },
             "empty=#{empty.inspect} got #{cap.inspect}"
    end

    cfg = base
    outputs = cfg['scheduled_jobs']['outputs']
    outputs['alarms_to'] = 'ops@example.com'
    cfg['security']['security_contact'] = 'github-advisory'
    divert = ConfigContract.unverifiable_divert_destinations(cfg, outputs)
    refute divert.any? { |entry| entry.start_with?('security_contact ') }, "sentinel got #{divert.inspect}"
  end

  def test_alarms_to_invisible_char_duplicate_of_security_contact_is_not_independent
    ["\u200Bops@example.com", "ops@example.com\uFEFF", "ops@\u200Bexample.com"].each do |dup|
      cfg = base
      cfg['security']['security_contact'] = 'ops@example.com'
      cfg['scheduled_jobs']['outputs']['alarms_to'] = dup
      assert_equal :error, rule(cfg, :alarms_to_independent)&.severity, "dup=#{dup.inspect}"
    end
  end

  def test_alarms_to_plain_duplicate_of_invisible_char_other_destination_is_not_independent
    ["\u200Bops@example.com", "ops@\u200Bexample.com"].each do |contact|
      cfg = base
      cfg['security']['security_contact'] = contact
      cfg['scheduled_jobs']['outputs']['alarms_to'] = 'ops@example.com'
      assert_equal :error, rule(cfg, :alarms_to_independent)&.severity, "contact=#{contact.inspect}"
    end

    cfg = base
    cfg['scheduled_jobs']['outputs']['index_path'] = "/var/steward/index.md\uFEFF"
    cfg['scheduled_jobs']['outputs']['alarms_to'] = '/var/steward/index.md'
    assert_equal :error, rule(cfg, :alarms_to_independent)&.severity, 'index_path with BOM'

    cfg = base
    cfg['issue_capture']['ledger_path'] = "/var/steward/\u200Bledger.md"
    cfg['scheduled_jobs']['outputs']['alarms_to'] = '/var/steward/ledger.md'
    assert_equal :error, rule(cfg, :alarms_to_independent)&.severity, 'ledger_path with ZWSP'
  end

  def test_padded_outside_index_still_warns_in_private_repo
    [' ../public-site/vulns.md', "\u200B/var/tmp/public.md", 'state/.. /../index.md'].each do |outside|
      cfg = base
      cfg['repositories'][0]['visibility'] = 'private'
      cfg['scheduled_jobs']['outputs']['index_path'] = outside
      w = rule(cfg, :destinations_unverifiable)
      assert w, "expected unverifiable warning for #{outside.inspect}"
      assert_includes w.message, 'index_path', "expected index_path in warning for #{outside.inspect}"
    end
  end

  def test_padded_outside_capture_state_paths_still_warn_in_private_repo
    %w[queue_path ledger_path checkpoint_path].each do |key|
      [' ../public-site/state.md', "\u200B/var/tmp/public.md", 'state/.. /../state.md'].each do |outside|
        cfg = base
        cfg['repositories'][0]['visibility'] = 'private'
        cfg['issue_capture'][key] = outside
        w = rule(cfg, :destinations_unverifiable)
        assert w, "expected unverifiable warning for #{key}=#{outside.inspect}"
        assert_includes w.message, "issue_capture.#{key}", "expected issue_capture.#{key} in warning for #{outside.inspect}"
      end
    end
  end

  def test_padded_or_invisible_outside_paths_still_error_in_public_repo
    [' /srv/i.md', "\u200B/srv/i.md", 'state/.. /../index.md', ' ../public-site/vulns.md'].each do |path|
      cfg = base
      cfg['repositories'][0]['visibility'] = 'public'
      cfg['scheduled_jobs']['outputs']['index_path'] = path
      assert_equal :error, rule(cfg, :index_not_public)&.severity, "index=#{path.inspect}"

      cfg = base
      cfg['repositories'][0]['visibility'] = 'public'
      cfg['issue_capture']['queue_path'] = path
      assert_equal :error, rule(cfg, :state_paths_not_public)&.severity, "queue=#{path.inspect}"
    end
  end

  def test_an_independent_alarms_to_is_fine
    # base's alarms_to (ops@example.com) differs from every other destination.
    assert_nil rule(base, :alarms_to_independent)
  end

  # The whole design rests on phase 1/2 errors suppressing phase 3. Prove it
  # directly: a config that would trip index_not_public AND carries a type
  # error must report the type error and phases_skipped, never the semantic
  # rule the type error masked.
  def test_a_type_error_suppresses_a_semantic_rule_that_would_otherwise_fire
    cfg = base
    cfg['repositories'] = [{ 'host' => 'github.com', 'visibility' => 'public', 'host_closes_on_merge' => false, 'maintainers' => [] }]
    cfg['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    cfg['secrets']['execute_contributor_code'] = 'yes'

    rules = check(cfg).map(&:rule)
    assert_includes rules, :type_boolean
    assert_includes rules, :phases_skipped
    refute_includes rules, :index_not_public
  end

  # --- Safe escape hatches ---
  #
  # Three rules fire on `precondition && !remedy`. The reds prove they fire when
  # the remedy is absent; the green never reaches the precondition at all. So
  # nothing otherwise pins the corner where the precondition IS met and the
  # adopter HAS applied the remedy the message tells them to apply.
  #
  # The two privacy rules (index_not_public, state_paths_not_public) get one
  # test per conjunct, not one test total: the absolute-path test pins
  # repo_relative?, the private-repo test pins public_repo?. A single test
  # can't pin both, because an absolute path short-circuits the `&&` before
  # public_repo? is ever evaluated. Don't consolidate these back to one test
  # each — that asymmetry is exactly why there are two.
  #
  # assert_nil passes trivially whenever the rule fails to fire for any
  # reason at all, so each assertion here is mutation-confirmed: drop any one
  # of the conjuncts across these rules and exactly one test below fails.
  #
  # This is the fail-closed direction, so it leaks nothing. It blocks every
  # correctly-configured adopter instead, which is the failure this corpus is
  # supposed to make impossible to ship unnoticed.

  def test_contributor_code_with_a_sandbox_is_fine
    cfg = base
    cfg['secrets']['execute_contributor_code'] = true
    cfg['secrets']['sandbox_available'] = true
    assert_nil rule(cfg, :sandbox_required)
  end

  def test_absolute_index_path_in_a_public_repo_is_fine
    cfg = base
    cfg['repositories'][0]['visibility'] = 'public'
    cfg['scheduled_jobs']['outputs']['index_path'] = '/var/steward/index.md'
    assert_nil rule(cfg, :index_not_public)
  end

  def test_absolute_state_paths_in_a_public_repo_is_fine
    cfg = base
    cfg['repositories'][0]['visibility'] = 'public'
    assert_nil rule(cfg, :state_paths_not_public)
  end
end

# --- Entrypoint: the real bin, not just the helpers ---
class EntrypointTest < Minitest::Test
  BIN = File.expand_path('../bin/config-lint', __dir__)

  def run_lint(*args)
    out = IO.popen([BIN, *args], err: [:child, :out], encoding: 'UTF-8', &:read)
    [out, $CHILD_STATUS.exitstatus]
  end

  def test_no_args_checks_both_in_repo_configs_and_passes
    out, status = run_lint
    assert_equal 0, status, out
    assert_match(/config\.template\.yaml/, out)
    assert_match(/setup\/config\.yaml/, out)
    assert_match(/OK/, out)
  end

  def test_help_states_the_boundary
    out, status = run_lint('--help')
    assert_equal 0, status
    assert_match(/statically decidable subset/, out)
    assert_match(/does not replace/, out)
  end

  def test_unreadable_path_exits_1_rather_than_crashing
    out, status = run_lint('no/such/config.yaml')
    assert_equal 1, status
    assert_match(/could not read/, out)
  end

  # The shipped template with a skill-less model job switched on, and its
  # `agent` flag written in a shape that is not the boolean true.
  def test_a_skill_less_job_with_a_non_boolean_agent_fails_the_run
    template = File.read(File.expand_path('../setup/config.template.yaml', __dir__), encoding: 'UTF-8')
    line = '    - { name: "mentions-sweep",     every: "24h", enabled: false, agent: true  }'
    assert_includes template, line
    ['"true"', '1', '~'].each do |agent|
      Dir.mktmpdir do |dir|
        path = File.join(dir, 'config.yaml')
        File.write(path, template.sub(line, %(    - { name: "mentions-sweep", every: "24h", enabled: true, agent: #{agent} })))
        out, status = run_lint(path)
        assert_equal 1, status, "agent: #{agent} passed\n#{out}"
        assert_match(/scheduled_jobs\.jobs\[3\]\.agent — expected true or false/, out)
      end
    end
  end

  def test_a_parse_violation_prints_its_rule_and_skips_the_phases
    out, status = run_lint(File.join(FIXTURE_ROOT, 'red-duplicate_key.yaml'))
    assert_equal 1, status
    assert_match(/red-duplicate_key\.yaml — 1 error\(s\), 0 warning\(s\)/, out)
    assert_match(/repositories/, out)
    assert_match(/NOT evaluated/, out)
  end

  def test_a_template_with_a_parse_violation_fails_the_run
    Dir.mktmpdir do |dir|
      root = File.expand_path('..', __dir__)
      %w[bin lib setup].each { |d| FileUtils.cp_r(File.join(root, d), dir) }
      File.open(File.join(dir, 'setup', 'config.template.yaml'), 'a') { |f| f.puts 'repositories: []' }
      out, status = run_in(dir)
      assert_equal 1, status, out
      assert_match(/config\.template\.yaml/, out)
      assert_match(/repositories/, out)
      assert_match(/statically decidable subset/, out)
    end
  end

  def test_a_too_deeply_nested_file_fails_without_skipping_the_next_target
    Dir.mktmpdir do |dir|
      deep = File.join(dir, 'deep.yaml')
      File.write(deep, "a: #{'[' * 5000}#{']' * 5000}\n")
      out, status = run_lint(deep, File.join(FIXTURE_ROOT, 'green-enabled.yaml'))
      assert_equal 1, status
      assert_match(/deep\.yaml: could not read/, out)
      assert_match(/green-enabled\.yaml — 0 error\(s\)/, out)
    end
  end

  # Runs the copy of bin/config-lint under `dir` with no arguments.
  def run_in(dir)
    out = IO.popen([File.join(dir, 'bin', 'config-lint')], err: [:child, :out], encoding: 'UTF-8', &:read)
    [out, $CHILD_STATUS.exitstatus]
  end
end

# --- Corpus: every rule has a fixture that provokes it ---
class CorpusTest < Minitest::Test
  BIN = File.expand_path('../bin/config-lint', __dir__)

  def self.red_fixtures
    Dir.glob(File.join(FIXTURE_ROOT, 'red-*.yaml')).sort
  end

  def rules_for(path)
    template = ConfigContract::Extract.load(
      File.expand_path('../setup/config.template.yaml', __dir__)
    )
    ConfigContract.check_file(path, template: template)
                  .select { |v| v.severity == :error }.map(&:rule)
  end

  def test_the_corpus_is_not_empty
    floor = ConfigContract::SEMANTIC_RULES.size + ConfigContract::PARSE_RULES.size + 4
    assert_operator self.class.red_fixtures.size, :>=, floor,
                    'red fixtures went missing — the corpus proves nothing if it does not load'
  end

  def test_green_fixture_passes_through_the_real_entrypoint
    out = IO.popen([BIN, File.join(FIXTURE_ROOT, 'green-enabled.yaml')], err: [:child, :out], encoding: 'UTF-8', &:read)
    assert_equal 0, $CHILD_STATUS.exitstatus, out
  end

  def test_marked_fixture_passes_through_the_real_entrypoint
    out = IO.popen([BIN, File.join(FIXTURE_ROOT, 'green-marked.yaml')], err: [:child, :out], encoding: 'UTF-8', &:read)
    assert_equal 0, $CHILD_STATUS.exitstatus, out
  end

  red_fixtures.each do |path|
    name = File.basename(path, '.yaml')
    expected = name.sub(/\Ared-/, '').to_sym

    define_method("test_#{name}_provokes_#{expected}") do
      actual = rules_for(path)
      assert_includes actual, expected,
                      "#{name} did not provoke #{expected} — got #{actual.inspect}"
    end

    define_method("test_#{name}_exits_nonzero") do
      IO.popen([BIN, path], err: [:child, :out], encoding: 'UTF-8', &:read)
      assert_equal 1, $CHILD_STATUS.exitstatus
    end
  end
end

# --- JOB_SKILLS stays in step with the template and skills/ ---
class JobSkillsMapTest < Minitest::Test
  ROOT = File.expand_path('..', __dir__)

  def template_job_names
    ConfigContract::Extract.load(File.join(ROOT, 'setup/config.template.yaml'))
                  .dig('scheduled_jobs', 'jobs').map { |j| j['name'] }
  end

  def test_the_map_covers_exactly_the_template_jobs
    assert_equal template_job_names.sort, ConfigContract::JOB_SKILLS.keys.sort
  end

  def test_every_mapped_skill_exists
    ConfigContract::JOB_SKILLS.values.compact.each do |skill|
      assert File.directory?(File.join(ROOT, 'skills', skill)), "skills/#{skill} is missing"
    end
  end

  def test_a_job_mapped_to_no_skill_really_has_none
    ConfigContract::JOB_SKILLS.select { |_, skill| skill.nil? }.each_key do |job|
      refute File.directory?(File.join(ROOT, 'skills', job)),
             "skills/#{job} now exists: map it in JOB_SKILLS"
    end
  end
end

# --- Anti-vacuity: a rule with no fixture fails the suite ---
class MetaTest < Minitest::Test
  def test_every_semantic_and_parse_rule_has_a_red_fixture
    covered = Dir.glob(File.join(FIXTURE_ROOT, 'red-*.yaml'))
                 .map { |p| File.basename(p, '.yaml').sub(/\Ared-/, '').to_sym }
    missing = (ConfigContract::SEMANTIC_RULES + ConfigContract::PARSE_RULES) - covered
    assert_empty missing,
                 "these rules have no red fixture, so nothing proves they fire: #{missing.inspect}"
  end

  def test_every_marker_rule_has_a_red_fixture
    covered = Dir.glob(File.join(FIXTURE_ROOT, 'red-*.yaml'))
                 .map { |p| File.basename(p, '.yaml').sub(/\Ared-/, '').to_sym }
    missing = ConfigContract::MARKER_RULES - covered
    assert_empty missing,
                 "these marker rules have no red fixture, so nothing proves they fire: #{missing.inspect}"
  end
end

# --- JOB_BLOCKS and MARKABLE_BLOCKS stay in step with the template ---
class MarkerMapTest < Minitest::Test
  TEMPLATE = ConfigContract::Extract.load(File.expand_path('../setup/config.template.yaml', __dir__)).freeze

  def test_markable_blocks_are_template_top_level_keys
    ConfigContract::MARKABLE_BLOCKS.each do |b|
      assert_includes TEMPLATE.keys, b, "#{b} is markable but is not a template block"
    end
  end

  def test_job_blocks_name_template_jobs_and_markable_blocks
    jobs = TEMPLATE.dig('scheduled_jobs', 'jobs').map { |j| j['name'] }
    ConfigContract::JOB_BLOCKS.each do |job, block|
      assert_includes jobs, job, "#{job} is not a template job"
      assert_includes ConfigContract::MARKABLE_BLOCKS, block, "#{block} is not markable"
    end
  end

  def test_every_markable_block_but_trust_has_a_job
    served = ConfigContract::JOB_BLOCKS.values.uniq
    # trust has no job, deliberately
    assert_equal (ConfigContract::MARKABLE_BLOCKS - ['trust']).sort, served.sort
  end
end

class MarkerTest < Minitest::Test
  TEMPLATE = ConfigContract::Extract.load(File.expand_path('../setup/config.template.yaml', __dir__)).freeze
  BASE = ConfigContract::Extract.load(File.join(FIXTURE_ROOT, 'green-enabled.yaml')).freeze
  BLOCKS = ConfigContract::MARKABLE_BLOCKS
  UNMARKABLE = %w[security secrets autonomy project repositories scope ci_and_gates scheduled_jobs].freeze

  def cfg
    Marshal.load(Marshal.dump(BASE))
  end

  def check(config)
    ConfigContract.check(config: config, template: TEMPLATE)
  end

  def rules(config)
    check(config).map(&:rule)
  end

  def keys_for(config, rule)
    check(config).select { |v| v.rule == rule }.map(&:key)
  end

  # Setup Section 0: a block with history is turned off, not marked, together with whatever depends on it.
  def job_off(config, name)
    config['scheduled_jobs']['jobs'].each { |j| j['enabled'] = false if j['name'] == name }
    config
  end

  def capture_off(config, job: true, chat: true)
    config['issue_capture']['enabled'] = false
    job_off(config, 'issue-capture') if job
    config['community']['chat']['monitor'] = false if chat
    config
  end

  # Deterministic chat-monitor and mentions-sweep jobs, which the lint accepts enabled (no agent, no skill needed).
  def with_chat_jobs(config)
    %w[chat-monitor mentions-sweep].each do |n|
      config['scheduled_jobs']['jobs'] << { 'name' => n, 'every' => '1h', 'enabled' => true, 'agent' => false }
    end
    config['community']['mentions_sweep']['enabled'] = true
    config
  end

  def errors(config)
    check(config).select { |v| v.severity == :error }.map(&:to_line)
  end

  def test_capture_turned_off_with_its_dependents_lints_clean
    assert_empty errors(capture_off(cfg))
    assert_empty errors(with_chat_jobs(cfg))
    assert_empty errors(job_off(capture_off(with_chat_jobs(cfg)), 'chat-monitor'))
    assert_includes rules(capture_off(with_chat_jobs(cfg))), :job_flag_agree
  end

  def test_the_mentions_job_on_with_the_sweep_off_is_refused
    on = with_chat_jobs(cfg)
    assert_empty errors(on)
    on['community']['mentions_sweep']['enabled'] = false
    index = on['scheduled_jobs']['jobs'].index { |j| j['name'] == 'mentions-sweep' }
    assert_equal ["scheduled_jobs.jobs[#{index}]"], keys_for(on, :job_flag_agree)
    assert_empty errors(job_off(on, 'mentions-sweep'))
  end

  def test_community_turned_off_with_its_jobs_lints_clean
    off = lambda do |c|
      c['community']['chat']['monitor'] = false
      c['community']['mentions_sweep']['enabled'] = false
      c
    end
    assert_empty errors(job_off(job_off(off.call(with_chat_jobs(cfg)), 'chat-monitor'), 'mentions-sweep'))
    assert_includes rules(job_off(off.call(with_chat_jobs(cfg)), 'mentions-sweep')), :job_flag_agree
    assert_includes rules(job_off(off.call(with_chat_jobs(cfg)), 'chat-monitor')), :job_flag_agree
  end

  def test_capture_flag_alone_does_not_turn_capture_off
    assert_includes rules(capture_off(cfg, job: false, chat: false)), :job_flag_agree
    assert_includes rules(capture_off(cfg, job: false, chat: false)), :chat_needs_capture_core
    assert_includes rules(capture_off(cfg, chat: false)), :chat_needs_capture_core
  end

  def test_absent_marker_changes_nothing
    absent = cfg
    absent.delete('not_applicable')
    empty = cfg
    empty['not_applicable'] = []
    assert_equal check(absent).map(&:to_line), check(empty).map(&:to_line)
  end

  def test_each_block_absent_when_marked
    BLOCKS.each do |b|
      c = cfg
      c.delete(b)
      c['not_applicable'] = [b]
      r = rules(c)
      assert_empty keys_for(c, :missing_key).grep(/\A#{b}(\.|\z)/), b
      refute_includes r, :phases_skipped, b
    end
  end

  def test_marked_empty_mapping_is_exempt
    BLOCKS.each do |b|
      c = cfg
      c[b] = {}
      c['not_applicable'] = [b]
      vs = check(c)
      assert_empty vs.select { |v| v.key.start_with?("#{b}.") || v.key == b }, b
      refute_includes vs.map(&:rule), :phases_skipped, b
    end
  end

  def test_unlisted_block_keeps_missing_key
    BLOCKS.each do |b|
      c = cfg
      c.delete(b)
      assert_includes keys_for(c, :missing_key).map { |k| k.split('.').first }, b
    end
  end

  def test_unmarkable_block_is_refused_and_not_exempt
    UNMARKABLE.each do |b|
      c = cfg
      c.delete(b)
      c['not_applicable'] = [b]
      r = rules(c)
      assert_includes r, :not_applicable_block, b
      assert_includes r, :missing_key, b
    end
    c = cfg
    c['security'] = {}
    c['not_applicable'] = ['security']
    assert_includes rules(c), :not_applicable_block
  end

  def test_non_list_marker_is_refused_and_exempts_nothing
    ['community', { 'community' => true }].each do |bad|
      c = cfg
      c.delete('community')
      c['not_applicable'] = bad
      r = rules(c)
      assert_includes r, :not_applicable_block, bad.inspect
      assert_includes r, :missing_key, bad.inspect
    end
  end

  def test_near_miss_entries_are_refused
    ['Community', ' trust', 'issue-capture', nil, 1].each do |bad|
      c = cfg
      c['not_applicable'] = [bad]
      assert_includes rules(c), :not_applicable_block, bad.inspect
    end
  end

  def test_near_miss_earns_no_exemption
    c = cfg
    c.delete('community')
    c['not_applicable'] = ['Community']
    assert_includes rules(c), :missing_key
  end

  def test_marked_block_with_content_conflicts
    BLOCKS.each do |b|
      c = cfg
      c['not_applicable'] = [b]
      assert_includes keys_for(c, :not_applicable_conflict), b
    end
  end

  def test_marked_block_as_empty_list_conflicts
    BLOCKS.each do |b|
      c = cfg
      c[b] = []
      c['not_applicable'] = [b]
      assert_includes keys_for(c, :not_applicable_conflict), b
    end
  end

  def test_marked_block_as_null_stays_unknown_key
    BLOCKS.each do |b|
      c = cfg
      c[b] = nil
      c['not_applicable'] = [b]
      r = rules(c)
      assert_includes r, :unknown_key, b
      assert_includes r, :not_applicable_conflict, b
    end
  end

  def test_exempt_block_is_skipped_by_type_phase
    c = cfg
    c['scheduled_jobs']['jobs'].each do |j|
      j['enabled'] = false if %w[issue-capture chat-monitor].include?(j['name'])
    end
    c.delete('issue_capture')
    c.delete('community')
    c['not_applicable'] = %w[issue_capture community]
    vs = check(c)
    assert_empty vs.select { |v| v.rule.to_s.start_with?('type_') }
    refute_includes vs.map(&:rule), :phases_skipped
  end

  def test_unmarked_empty_block_keeps_its_type_checks
    c = cfg
    c['community'] = {}
    assert_includes keys_for(c, :type_boolean), 'community.chat.monitor'
  end

  # Mark blocks: delete them and list them.
  def marked(c, *blocks)
    blocks.each { |b| c.delete(b) }
    c['not_applicable'] = blocks
    c
  end

  def set_job(c, name, enabled)
    c['scheduled_jobs']['jobs'].each { |j| j['enabled'] = enabled if j['name'] == name }
  end

  def test_enabled_job_on_a_marked_block_is_refused
    c = marked(cfg, 'labels')
    set_job(c, 'label-sync', true)
    assert_includes rules(c), :not_applicable_job
    refute_includes rules(c), :phases_skipped
  end

  def test_normalized_job_name_is_caught
    c = marked(cfg, 'labels')
    c['scheduled_jobs']['jobs'].each { |j| j['name'] = 'Label_Sync' if j['name'] == 'label-sync' }
    assert_includes rules(c), :not_applicable_job
    refute_includes rules(c), :phases_skipped
  end

  def test_every_mapped_job_is_refused_on_its_block
    {
      'chat-monitor' => 'community',
      'mentions-sweep' => 'community',
      'issue-capture' => 'issue_capture',
      'label-sync' => 'labels'
    }.each do |job, block|
      c = marked(cfg, block)
      c['scheduled_jobs']['jobs'] << { 'name' => job, 'every' => '1h', 'enabled' => true, 'agent' => false } \
        unless c['scheduled_jobs']['jobs'].any? { |j| j['name'] == job }
      set_job(c, job, true)
      assert_includes rules(c), :not_applicable_job, job
    end
  end

  def test_disabled_job_on_a_marked_block_is_fine
    c = marked(cfg, 'labels')
    set_job(c, 'label-sync', false)
    refute_includes rules(c), :not_applicable_job
    refute_includes rules(c), :phases_skipped
  end

  def capture_marked
    c = marked(cfg, 'issue_capture')
    c['community']['chat']['monitor'] = false
    set_job(c, 'issue-capture', false)
    c['security']['security_contact'] = ''
    c['scheduled_jobs']['outputs']['alarms_to'] = ''
    c
  end

  def test_marked_capture_needs_a_divert_destination
    c = capture_marked
    assert_includes rules(c), :not_applicable_divert
    refute_includes rules(c), :phases_skipped
  end

  def test_either_destination_satisfies_the_divert
    c = capture_marked
    c['security']['security_contact'] = 'github-advisory'
    refute_includes rules(c), :not_applicable_divert
    refute_includes rules(c), :phases_skipped
    c = capture_marked
    c['scheduled_jobs']['outputs']['alarms_to'] = 'ops@example.com'
    refute_includes rules(c), :not_applicable_divert
    refute_includes rules(c), :phases_skipped
  end

  def test_unmarked_capture_has_no_new_divert_rule
    c = cfg
    c['security']['security_contact'] = ''
    c['scheduled_jobs']['outputs']['alarms_to'] = ''
    refute_includes rules(c), :not_applicable_divert
    refute_includes rules(c), :phases_skipped
  end

  def divert_warning(config)
    check(config).find { |v| v.rule == :destinations_unverifiable }
  end

  def test_marked_capture_lists_divert_destinations_for_confirmation
    c = capture_marked
    set_job(c, 'announcements', false)
    c['scheduled_jobs']['outputs']['alarms_to'] = 'SECURITY-reports.md'
    c['security']['security_contact'] = 'security@example.com'
    w = divert_warning(c)
    refute_nil w, 'a marked issue_capture must still surface the divert destinations'
    assert_equal :warning, w.severity
    assert_includes w.message, "alarms_to 'SECURITY-reports.md'"
    assert_includes w.message, "security_contact 'security@example.com'"
    assert_includes w.message, 'relying on the vulnerability divert'
    refute_includes w.message, 'autonomous capture'
  end

  def test_marked_capture_with_only_the_sentinel_has_no_divert_warning
    c = capture_marked
    set_job(c, 'announcements', false)
    c['security']['security_contact'] = 'github-advisory'
    c['scheduled_jobs']['outputs']['index_path'] = ''
    assert_nil divert_warning(c)
  end

  def test_unmarked_capture_off_keeps_todays_warning_scope
    c = cfg
    c['community']['chat']['monitor'] = false
    c['issue_capture']['enabled'] = false
    set_job(c, 'issue-capture', false)
    set_job(c, 'announcements', false)
    set_job(c, 'issue-autoclose', false) # its own index check isn't the divert scope this pins
    c['scheduled_jobs']['outputs']['alarms_to'] = 'SECURITY-reports.md'
    assert_nil divert_warning(c)
  end

  def test_unfilled_template_still_passes
    vs = check(Marshal.load(Marshal.dump(TEMPLATE)))
    assert_empty vs.select { |v| v.severity == :error }.map(&:to_line)
    refute_includes vs.map(&:rule), :phases_skipped
  end

  def test_marked_config_still_trips_unrelated_rules
    c = marked(cfg, 'community', 'issue_capture', 'labels', 'trust')
    %w[issue-capture chat-monitor label-sync].each { |j| set_job(c, j, false) }
    c['security']['security_contact'] = 'github-advisory'
    c['repositories'][0]['visibility'] = 'public'
    c['scheduled_jobs']['outputs']['index_path'] = 'state/index.md'
    set_job(c, 'announcements', true)
    assert_includes rules(c), :index_not_public
    refute_includes rules(c), :phases_skipped
  end
end
