# frozen_string_literal: true

require_relative "sandbox"
require "json"
require "digest"
require "tmpdir"

module CheckEnvironment
  ROOT = File.expand_path("..", __dir__)
  module_function

  def input_id(task)
    inputs = [task.digest, task.config.digest, task.environment_image.name]
    inputs << Digest::SHA256.file(__FILE__).hexdigest
    %w[findings.rb type_check.rb archspec.rb database_consistency.yml rubocop_behavioral.yml].each do |file|
      inputs << Digest::SHA256.file(File.join(ROOT, "modes/checks", file)).hexdigest
    end
    Digest::SHA256.hexdigest(inputs.join("/"))
  end

  def baseline_path(task)
    task.config.root.join("baselines", "#{task.name}.json")
  end

  def install(env, task, baseline: true)
    env.exec!("rm -rf /opt/verify/checks /opt/verify/hooks; mkdir -p /opt/verify/checks /opt/verify/hooks")
    %w[checks hooks].each { |dir| env.upload("#{ROOT}/modes/#{dir}/.", "/opt/verify/#{dir}") }
    return unless baseline
    path = baseline_path(task)
    raise "Stale baseline for #{task.name}" unless JSON.parse(path.read).fetch("id") == input_id(task)
    env.upload(path, "/opt/verify/baseline.json")
  end

  def offline(task)
    env = Stage2Sandbox.new(image: task.environment_image, resources: task.environment.resources,
                           network: Lemans::Config::NetworkPolicy.new("none"))
    env.start
    Lemans::Trial::Setup.new(task, files: task.setup.files, commands: task.setup.commands, seed: task.seed?).execute!(env)
    yield env
  ensure
    env&.stop
  end

  def types(env)
    env.exec!(<<~'SH', timeout: 180)
      set -eu
      cp -a /opt/verify/sorbet-base/sorbet /app/sorbet
      sed -i '/ignore=.*\.rb/d' sorbet/config
      printf '%s\n' '--parser=prism' '--enable-experimental-rbs-comments' >>sorbet/config
      RAILS_ENV=test BUNDLE_GEMFILE=/opt/verify/Gemfile bundle exec tapioca dsl --environment test --workers 2 >/tmp/dsl.log
      ruby -r/opt/verify/checks/type_check -e 'TypeCheck.prepare'
      chmod -R a+rX,go-w /opt/verify/type-baseline
    SH
  end

  def run(env, names)
    code = "require '/opt/verify/checks/findings'; puts JSON.generate(#{names.inspect}.map { |name| Findings.run(name) })"
    res = env.exec!("ruby -e #{Shellwords.escape(code)}", timeout: 240)
    JSON.parse(res.output)
  end
end
