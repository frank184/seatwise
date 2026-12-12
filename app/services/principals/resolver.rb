module Principals
  Principal = Data.define(:type, :identity)

  class Resolver
    class AmbiguousPrincipal < StandardError
    end

    ACTOR_TYPES = %i[customer guest staff admin].freeze

    def self.call(**identities)
      supplied =
        ACTOR_TYPES.filter_map do |type|
          identity = identities[type]
          Principal.new(type:, identity:) if identity
        end

      raise AmbiguousPrincipal, "Only one principal may be resolved" if supplied.size > 1

      supplied.first
    end
  end
end
