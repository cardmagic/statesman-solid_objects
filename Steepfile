# rbs_inline: enabled

require "pathname"

# @rbs core_root: String
core_root = Pathname(Gem::Specification.find_by_name("solid_objects").full_gem_path).relative_path_from(Pathname(__dir__).expand_path).to_s

target :adapter do
  signature File.join(core_root, "sig/generated")
  signature File.join(core_root, "sig/support")
  signature "sig/generated"
  check "lib"

  configure_code_diagnostics(Diagnostic::Ruby.lenient)
end
