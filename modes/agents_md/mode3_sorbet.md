Run `bin/rails test` to verify your changes against the application test suite. You may update or add application tests when required by the feature ticket.

This workspace includes Sorbet with pre-generated Tapioca RBIs. Run `bin/verify` to check your changes with `srb tc` (and update RBIs if you add migrations or DSL definitions) before finishing. Use `# typed: true` and comment-based RBS signatures (`#:`) or RBI files rather than `extend T::Sig` (`sorbet-runtime` is not in the application Gemfile).
