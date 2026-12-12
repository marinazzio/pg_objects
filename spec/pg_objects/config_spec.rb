# frozen_string_literal: true

require 'fileutils'
require 'pathname'
require 'tmpdir'

RSpec.describe PgObjects::Config do
  after { described_class.reset_config }

  describe 'gem configuration' do
    subject { PgObjects.config }

    it 'has default before path' do
      expect(subject.before_path).to eq('db/objects/before')
    end

    it 'has default after path' do
      expect(subject.after_path).to eq('db/objects/after')
    end

    it 'has default extensions value' do
      expect(subject.extensions).to eq(['sql'])
    end

    it 'has default silent value' do
      expect(subject.silent).to be_falsy
    end

    it 'enables auto_hook_migrations by default' do
      expect(subject.auto_hook_migrations).to be(true)
    end

    it 'disables auto_detect_dependencies by default' do
      expect(subject.auto_detect_dependencies).to be(false)
    end

    it 'enables transactional by default' do
      expect(subject.transactional).to be(true)
    end

    it 'has default hook_tasks covering migrate, schema:load and migrate:redo' do
      expect(subject.hook_tasks).to eq(
        'db:migrate' => %i[before after],
        'db:schema:load' => %i[after],
        'db:migrate:redo' => %i[before after]
      )
    end
  end

  describe 'custom configuration from block' do
    before do
      @old_config = PgObjects.config

      PgObjects.configure do |config|
        config.before_path = 'block_config/db/objects/before'
        config.after_path = 'block_config/db/objects/after'
        config.extensions = %w[sql erb block_config]
        config.silent = true
        config.auto_detect_dependencies = true
      end
    end

    it 'loads auto_detect_dependencies' do
      expect(PgObjects.config.auto_detect_dependencies).to be(true)
    end

    it 'loads before path' do
      expect(PgObjects.config.before_path).to eq('block_config/db/objects/before')
    end

    it 'loads after path' do
      expect(PgObjects.config.after_path).to eq('block_config/db/objects/after')
    end

    it 'loads extensions' do
      expect(PgObjects.config.extensions).to match_array(%w[block_config sql erb])
    end

    it 'loads silent' do
      expect(PgObjects.config.silent).to be_truthy
    end
  end

  describe 'deferred YAML loading' do
    before { described_class.instance_variable_set(:@yaml_loaded, false) }

    after { described_class.instance_variable_set(:@yaml_loaded, false) }

    context 'when Rails is defined with a root' do
      let(:rails_root) { Dir.mktmpdir }

      before do
        FileUtils.mkdir_p(File.join(rails_root, 'config'))
        File.write(File.join(rails_root, 'config', 'pg_objects.yml'), "directories:\n  before: rails_root/before\n")
        stub_const('Rails', double('Rails', root: Pathname.new(rails_root))) # rubocop:disable RSpec/VerifiedDoubles
      end

      after { FileUtils.remove_entry(rails_root) }

      it 'loads the YAML from Rails.root regardless of the current working directory' do
        Dir.mktmpdir do |elsewhere|
          Dir.chdir(elsewhere) do
            expect(PgObjects.config.before_path).to eq('rails_root/before')
          end
        end
      end
    end

    context 'when Rails is defined without a root (railtie loaded, app not booted)' do
      let(:cwd) { Dir.mktmpdir }

      before do
        stub_const('Rails', Module.new)
        FileUtils.mkdir_p(File.join(cwd, 'config'))
        File.write(File.join(cwd, 'config', 'pg_objects.yml'), "directories:\n  before: cwd/before\n")
      end

      after { FileUtils.remove_entry(cwd) }

      it 'falls back to the CWD-relative path' do
        Dir.chdir(cwd) do
          expect(PgObjects.config.before_path).to eq('cwd/before')
        end
      end
    end

    context 'without Rails' do
      let(:cwd) { Dir.mktmpdir }

      before do
        hide_const('Rails')
        FileUtils.mkdir_p(File.join(cwd, 'config'))
        File.write(File.join(cwd, 'config', 'pg_objects.yml'), "directories:\n  before: cwd/before\n")
      end

      after { FileUtils.remove_entry(cwd) }

      it 'loads the YAML from the current working directory' do
        Dir.chdir(cwd) do
          expect(PgObjects.config.before_path).to eq('cwd/before')
        end
      end
    end
  end

  describe 'configuration precedence (initializer > YAML > defaults)' do
    let(:cwd) { Dir.mktmpdir }

    before do
      described_class.instance_variable_set(:@yaml_loaded, false)
      hide_const('Rails')
      FileUtils.mkdir_p(File.join(cwd, 'config'))
    end

    after do
      described_class.instance_variable_set(:@yaml_loaded, false)
      FileUtils.remove_entry(cwd)
    end

    context 'when both YAML and an initializer set the same key' do
      before do
        File.write(File.join(cwd, 'config', 'pg_objects.yml'), "directories:\n  before: yaml/before\n")
      end

      it 'applies the initializer value' do
        Dir.chdir(cwd) do
          PgObjects.configure { |config| config.before_path = 'initializer/before' }

          expect(PgObjects.config.before_path).to eq('initializer/before')
        end
      end
    end

    context 'when only YAML sets the key' do
      before do
        File.write(File.join(cwd, 'config', 'pg_objects.yml'), "directories:\n  before: yaml/before\n")
      end

      it 'applies the YAML value over the default' do
        Dir.chdir(cwd) do
          expect(PgObjects.config.before_path).to eq('yaml/before')
        end
      end
    end

    context 'when neither YAML nor an initializer sets the key' do
      it 'applies the default value' do
        Dir.chdir(cwd) do
          expect(PgObjects.config.before_path).to eq('db/objects/before')
        end
      end
    end
  end

  describe 'custom configuration from YAML' do
    let(:config_path) { 'spec/fixtures/pg_objects.yml' }

    before do
      described_class.load_from_yaml(config_path)
    end

    it 'loads before path' do
      expect(PgObjects.config.before_path).to eq('yaml/objects/before')
    end

    it 'loads after path' do
      expect(PgObjects.config.after_path).to eq('yaml/objects/after')
    end

    it 'loads extensions' do
      expect(PgObjects.config.extensions).to match_array(%w[yaml sql txt])
    end

    it 'loads silent' do
      expect(PgObjects.config.silent).to be_truthy
    end
  end

  describe 'loading from a missing YAML file' do
    let(:config_path) { 'spec/fixtures/does_not_exist.yml' }

    before { PgObjects.configure { |config| config.before_path = 'preset/before' } }

    it 'does not raise and leaves the existing config unchanged', :aggregate_failures do
      expect { described_class.load_from_yaml(config_path) }.not_to raise_error
      expect(PgObjects.config.before_path).to eq('preset/before')
    end
  end

  describe 'loading from a malformed YAML file' do
    let(:config_path) { 'spec/fixtures/pg_objects_malformed.yml' }

    before { PgObjects.configure { |config| config.before_path = 'preset/before' } }

    it 'does not raise and preserves the existing config', :aggregate_failures do
      allow(described_class).to receive(:warn)

      expect { described_class.load_from_yaml(config_path) }.not_to raise_error
      expect(PgObjects.config.before_path).to eq('preset/before')
    end

    it 'warns about the malformed file' do
      expect { described_class.load_from_yaml(config_path) }
        .to output(/Ignoring malformed YAML config.*pg_objects_malformed/).to_stderr
    end
  end

  describe 'custom configuration from YAML with auto_hook_migrations: false' do
    let(:config_path) { 'spec/fixtures/pg_objects_auto_hook_false.yml' }

    before do
      PgObjects.configure { |config| config.auto_hook_migrations = true }
      described_class.load_from_yaml(config_path)
    end

    it 'applies auto_hook_migrations: false, overriding a previously truthy value' do
      expect(PgObjects.config.auto_hook_migrations).to be(false)
    end
  end

  describe 'custom configuration from YAML with transactional: false' do
    let(:config_path) { 'spec/fixtures/pg_objects_transactional_false.yml' }

    before do
      PgObjects.configure { |config| config.transactional = true }
      described_class.load_from_yaml(config_path)
    end

    it 'applies transactional: false, overriding a previously truthy value' do
      expect(PgObjects.config.transactional).to be(false)
    end
  end

  describe 'custom configuration from YAML with auto_detect_dependencies: true' do
    let(:config_path) { 'spec/fixtures/pg_objects_auto_detect_dependencies.yml' }

    before { described_class.load_from_yaml(config_path) }

    it 'applies auto_detect_dependencies: true' do
      expect(PgObjects.config.auto_detect_dependencies).to be(true)
    end
  end

  describe 'custom configuration from YAML with silent: false' do
    let(:config_path) { 'spec/fixtures/pg_objects_silent_false.yml' }

    before do
      PgObjects.configure { |config| config.silent = true }
      described_class.load_from_yaml(config_path)
    end

    it 'applies silent: false, overriding a previously truthy value' do
      expect(PgObjects.config.silent).to be(false)
    end
  end

  describe 'custom configuration from YAML with blank values' do
    let(:config_path) { 'spec/fixtures/pg_objects_blank_values.yml' }

    before do
      PgObjects.configure do |config|
        config.before_path = 'preset/before'
        config.extensions = ['sql']
        config.silent = true
      end
      described_class.load_from_yaml(config_path)
    end

    it 'ignores blank string and empty array values', :aggregate_failures do
      expect(PgObjects.config.before_path).to eq('preset/before')
      expect(PgObjects.config.extensions).to eq(['sql'])
    end

    it 'still applies boolean false' do
      expect(PgObjects.config.silent).to be(false)
    end
  end

  describe 'custom configuration from YAML with pathological values' do
    # empty directories hash (missing before/after), empty extensions, null silent
    let(:config_path) { 'spec/fixtures/pg_objects_pathological.yml' }

    before do
      PgObjects.configure do |config|
        config.before_path = 'preset/before'
        config.after_path = 'preset/after'
        config.extensions = %w[preset]
        config.silent = true
      end
      described_class.load_from_yaml(config_path)
    end

    it 'does not crash and preserves every preset value', :aggregate_failures do
      expect(PgObjects.config.before_path).to eq('preset/before')
      expect(PgObjects.config.after_path).to eq('preset/after')
      expect(PgObjects.config.extensions).to eq(%w[preset])
      expect(PgObjects.config.silent).to be(true)
    end
  end

  describe 'partial YAML config' do
    before { described_class.load_from_yaml(config_path) }

    context 'with only directories set' do
      let(:config_path) { 'spec/fixtures/pg_objects_directories_only.yml' }

      it 'applies directories and preserves other defaults', :aggregate_failures do
        expect(PgObjects.config.before_path).to eq('yaml/only/before')
        expect(PgObjects.config.after_path).to eq('yaml/only/after')
        expect(PgObjects.config.extensions).to eq(['sql'])
        expect(PgObjects.config.silent).to be(false)
      end
    end

    context 'with only extensions set' do
      let(:config_path) { 'spec/fixtures/pg_objects_extensions_only.yml' }

      it 'applies extensions and preserves path defaults', :aggregate_failures do
        expect(PgObjects.config.extensions).to match_array(%w[erb txt])
        expect(PgObjects.config.before_path).to eq('db/objects/before')
        expect(PgObjects.config.after_path).to eq('db/objects/after')
      end
    end

    context 'with only silent set' do
      let(:config_path) { 'spec/fixtures/pg_objects_silent_only.yml' }

      it 'applies silent and preserves path/extension defaults', :aggregate_failures do
        expect(PgObjects.config.silent).to be(true)
        expect(PgObjects.config.before_path).to eq('db/objects/before')
        expect(PgObjects.config.extensions).to eq(['sql'])
      end
    end
  end

  describe 'partial YAML config over a customized config' do
    let(:config_path) { 'spec/fixtures/pg_objects_extensions_only.yml' }

    before do
      PgObjects.configure do |config|
        config.before_path = 'preset/before'
        config.silent = true
      end
      described_class.load_from_yaml(config_path)
    end

    it 'applies present keys and leaves omitted keys at their previously set values', :aggregate_failures do
      expect(PgObjects.config.extensions).to match_array(%w[erb txt])
      expect(PgObjects.config.before_path).to eq('preset/before')
      expect(PgObjects.config.silent).to be(true)
    end
  end
end
