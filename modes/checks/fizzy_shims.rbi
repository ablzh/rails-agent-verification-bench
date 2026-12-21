# typed: true
# frozen_string_literal: true

# Minimal baseline shims for Fizzy@8112b3d on SQLite + Rails 8.2.0.alpha + Tapioca 0.20.0:
# - ActiveSupport::Multibyte::Chars was removed in Rails 8.2 while Tapioca DSL RBIs still cite it.
# - Bundler::ConnectionPool, RequireHooks, Parser, and ZipKit SORD placeholders are referenced
#   by generated gem RBIs when verification gems are excluded.
# - Sentry, Stripe, S3Service, RailsStructuredLogging, FreeV1Subscription, and Filter::PERMITTED_PARAMS
#   are optional SaaS/prod/concern-defined constants referenced in unmodified Fizzy baseline files.

module ActiveSupport
  module Multibyte
    class Chars; end
  end
end

module Bundler
  module ConnectionPool
    module ForkTracker; end
  end
end

module RequireHooks
  module LoadIseq; end
end

module Parser
  module Builders
    class Default; end
  end

  module Source
    class Range; end
  end
end

class StoredReader; end
class InflatingReader; end
class SORD_ERROR_ZlibDeflater; end

module Sentry
  module Rails
    module ActionCableExtensions
      module Connection; end
    end
  end
end

module Yabeda
  class TestAdapter; end
end

module Queenbee
  module Testing
    module Client; end
  end
end

module Stripe
  class Subscription; end
end

module RailsStructuredLogging; end
class FreeV1Subscription; end

module ActiveRecord
  module ConnectionAdapters
    class AbstractMysqlAdapter; end
    module MySQL
      class TypeMetadata; end
      class SchemaDumper; end
    end
  end
end

module ActionPack
  class Passkey; end
end

module Passkey
  class Authenticator; end
end

module Command
  class Parser; end
end

module ActiveStorage
  class Service
    class S3Service; end
  end
end

class Filter
  PERMITTED_PARAMS = T.let(T.untyped, T.untyped)
end
