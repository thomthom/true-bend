module TT::Plugins::TrueBend
  # Tells whether SketchUp shows the faces and the edges that are nested in an
  # instance.
  class EntityVisibility

    # @param [Sketchup::Model] model
    def initialize(model)
      @model = model
      @active_path = model.active_path || []
      # `Sketchup::Model#drawing_element_visible?` was added in SketchUp 2020.
      @model_reports_visibility = model.respond_to?(:drawing_element_visible?)
      # The entities of one instance share their `instances` Array.
      @paths = {}.compare_by_identity
    end

    # @param [Sketchup::Face, Sketchup::Edge] entity
    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    #   An instance in the active entities of the model, followed by the
    #   nested instances that lead to the entity.
    # @return [Boolean]
    def visible?(entity, instances)
      return none_hidden?(instances + [entity]) unless @model_reports_visibility

      # The path never ends in an instance, because the method raises for
      # such a path before SketchUp 2026. An entity in a hidden instance is
      # reported as not visible.
      path = (@paths[instances] ||= @active_path + instances + [nil])
      path[-1] = entity
      # rubocop:disable-next SketchupSuggestions/Compatibility
      @model.drawing_element_visible?(path)
    end

    private

    # Unlike SketchUp, this doesn't take into account that the view can be set
    # to show hidden geometry and hidden objects.
    #
    # @param [Array<Sketchup::Drawingelement>] entities
    # @return [Boolean]
    def none_hidden?(entities)
      entities.none? { |entity| entity.hidden? || !entity.layer.visible? }
    end

  end # class
end # module
