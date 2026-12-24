# frozen_string_literal: true

require "digest"
require "yaml"

abort "Usage: ruby repro/archive.rb BENCH NEW_PRIVATE_DIRECTORY" unless ARGV.size == 2
bench, destination = ARGV.map { |path| File.expand_path(path) }
profiles = YAML.safe_load_file(File.join(bench, "bench.yml")).fetch("environment").fetch("profiles")
images = %w[fizzy fizzy_billing].to_h { |key| [key, profiles.fetch(key).fetch("image")] }
abort "Expected two immutable image IDs" unless images.values.uniq.size == 2 &&
  images.values.all? { |image| image.match?(/\Asha256:[a-f0-9]{64}\z/) }

# Export images by immutable ID only. No running containers, volumes or auth files.
File.umask(0o077)
Dir.mkdir(destination, 0o700)
Dir.chdir(destination) do
  File.write("images.txt", images.map { |key, id| "#{key} #{id}\n" }.join)
  system("docker", "image", "save", "--output", "images.tar.partial", *images.values, exception: true)
  File.rename("images.tar.partial", "images.tar")
  checks = %w[images.txt images.tar].map { |path| "#{Digest::SHA256.file(path).hexdigest}  #{path}\n" }
  File.write("SHA256SUMS", checks.join)
end
puts "Private Docker archive written to #{destination}"
