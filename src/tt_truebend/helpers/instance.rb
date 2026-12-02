module TT::Plugins::TrueBend
  module InstanceHelper

    private

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Sketchup::ComponentInstance, Sketchup::Group]
    def ensure_groups_are_uniqe(instance)
      if instance.is_a?(Sketchup::Group)
        instance.make_unique
      else
        instance
      end
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] entity
    def instance?(entity)
      entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Sketchup::ComponentDefinition]
    def definition(instance)
      if instance.respond_to?(:definition)
        begin
          return instance.definition
        rescue # rubocop:disable Style/RescueStandardError
          # Previously this was the first check, but too many extensions modify
          # Sketchup::Group.definition with a method which is bugged so to avoid
          # all the complaints about extensions not working due to this the call
          # is trapped is a rescue block and any errors will make it fall back
          # to using the old way of finding the group definition.
        end
      end
      if instance.is_a?(Sketchup::Group)
        return instance.entities.parent
      end

      nil # Given entity was not an instance of an definition.
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Boolean] Whether the instance is a procedural component that
    #   `BendProcedure` generates the geometry of.
    def bent?(instance)
      return false unless defined?(BendProcedure)

      BendProcedure.registered.generates?(definition(instance))
    end

    # The geometry that a bend of the instance is made from. For an instance
    # that is already bent it is the control geometry, so that the instance is
    # bent again from its original shape.
    #
    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Sketchup::Entities]
    def source_entities(instance)
      # The control geometry is what is open for editing in a procedural
      # component, whichever procedure it has.
      return instance.model.active_entities if open?(instance)

      definition = definition(instance)
      return definition.entities unless bent?(instance)

      # rubocop:disable-next SketchupSuggestions/Compatibility
      definition.control_entities
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Geom::BoundingBox] The bounds of {#source_entities}, in the
    #   coordinates of the definition.
    def source_bounds(instance)
      return open_source_bounds(instance) if open?(instance)

      bent?(instance) ? source_entities(instance).bounds : definition(instance).bounds
    end

    # SketchUp reports the instance that is open for editing as if it were not
    # transformed, and the entities in it in the coordinates of the model.
    #
    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Boolean] Whether the instance is the one that is open for
    #   editing.
    def open?(instance)
      path = instance.model.active_path
      !path.nil? && path.last == instance
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Geom::Transformation] The transformation of the instance, also
    #   when it is open for editing.
    def placement(instance)
      open?(instance) ? instance.model.edit_transform : instance.transformation
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance The
    #   instance that is open for editing.
    # @return [Geom::BoundingBox] See {#source_bounds}.
    def open_source_bounds(instance)
      to_definition = instance.model.edit_transform.inverse
      bounds = Geom::BoundingBox.new
      source_entities(instance).each { |entity|
        points = bounding_points(entity)
        bounds.add(points.map { |point| point.transform(to_definition) }) unless points.empty?
      }
      bounds
    end

    # @param [Sketchup::Drawingelement] entity An entity in the instance that
    #   is open for editing.
    # @return [Array<Geom::Point3d>] Points in the coordinates of the model.
    #   Converted to the coordinates of the definition, their bounds are the
    #   bounds of the entity.
    def bounding_points(entity)
      # The edges of a face have its bounds.
      return [] if entity.is_a?(Sketchup::Face)
      return entity.vertices.map(&:position) if entity.is_a?(Sketchup::Edge)
      # The bounds of other entities, such as guides and text, can come out
      # too large.
      return box_corners(entity.bounds) unless instance?(entity)

      # The bounds of an instance are those of the box around its definition.
      box_corners(definition(entity).bounds).map { |corner|
        corner.transform(entity.transformation)
      }
    end

    # @param [Geom::BoundingBox] box
    # @return [Array<Geom::Point3d>]
    def box_corners(box)
      box.empty? ? [] : Array.new(8) { |index| box.corner(index) }
    end

  end
end # module
