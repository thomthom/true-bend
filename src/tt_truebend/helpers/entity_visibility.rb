module TT::Plugins::TrueBend
  # Tells whether SketchUp shows the faces and the edges that are nested in an
  # instance, and whether it shows them although they are hidden.
  #
  # The instance itself is treated as shown, also when it is hidden, because
  # the user selected it.
  class EntityVisibility

    # @param [Sketchup::Model] model
    def initialize(model)
      @model = model
      @active_path = model.active_path || []
      # `Sketchup::Model#drawing_element_visible?` and the rendering option
      # were added in SketchUp 2020.
      @model_reports_visibility = model.respond_to?(:drawing_element_visible?)
      options = @model_reports_visibility ? model.rendering_options : {}
      @view_shows_hidden_geometry = options['DrawHiddenGeometry']
      # The entities of one instance share their `instances` Array.
      @paths = {}.compare_by_identity
      @in_hidden_instance = {}.compare_by_identity
    end

    # @param [Sketchup::Face, Sketchup::Edge] entity
    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    #   An instance in the active entities of the model, or the instance that
    #   is open for editing, followed by the nested instances that lead to the
    #   entity.
    # @return [Boolean]
    def visible?(entity, instances)
      # SketchUp only shows soft edges as hidden geometry.
      return false if soft_edge?(entity) && !@view_shows_hidden_geometry
      return true if model_shows?(entity, instances)

      # SketchUp reports everything in a hidden instance as not shown.
      return false unless hidden?(instances.first)

      nested = instances.drop(1) << entity
      nested.none? { |element| hidden?(element) }
    end

    # @param [Sketchup::Face, Sketchup::Edge] entity An entity that is
    #   visible.
    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    #   See {#visible?}.
    # @return [Boolean] Whether the entity is hidden, or in a hidden instance.
    #   It is then only shown because the view shows hidden geometry or
    #   hidden objects, or because the user selected a hidden instance.
    def shown_although_hidden?(entity, instances)
      return true if entity.hidden?

      @in_hidden_instance.fetch(instances) {
        @in_hidden_instance[instances] = instances.any? { |instance| hidden?(instance) }
      }
    end

    private

    # @param [Sketchup::Face, Sketchup::Edge] entity
    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    # @return [Boolean]
    def model_shows?(entity, instances)
      # Before SketchUp 2020 the view could also show hidden geometry, which
      # this doesn't take into account.
      unless @model_reports_visibility
        return instances.none? { |instance| hidden?(instance) } && !hidden?(entity)
      end

      # The path never ends in an instance, because the method raises for
      # such a path before SketchUp 2026.
      path = (@paths[instances] ||= path_to(instances) + [nil])
      path[-1] = entity
      # rubocop:disable-next SketchupSuggestions/Compatibility
      @model.drawing_element_visible?(path)
    end

    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    # @return [Array<Sketchup::ComponentInstance, Sketchup::Group>] The
    #   instances that lead from the model to the entities of the last one.
    def path_to(instances)
      # The instance that is open for editing ends the active path.
      nested = instances.first == @active_path.last ? instances.drop(1) : instances
      @active_path + nested
    end

    # @param [Sketchup::Drawingelement] entity
    # @return [Boolean] Whether the entity is hidden itself, or by its tag.
    def hidden?(entity)
      return true if entity.hidden?

      tag = entity.layer
      return true unless tag.visible?

      # Tag folders were added in SketchUp 2021.
      folder = tag.respond_to?(:folder) ? tag.folder : nil
      while folder
        return true unless folder.visible?

        folder = folder.folder
      end
      false
    end

    # @param [Sketchup::Face, Sketchup::Edge] entity
    # @return [Boolean]
    def soft_edge?(entity)
      entity.is_a?(Sketchup::Edge) && entity.soft?
    end

  end # class
end # module
