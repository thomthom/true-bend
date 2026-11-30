#-------------------------------------------------------------------------------
#
# Thomas Thomassen
# thomas[at]thomthom[dot]net
#
#-------------------------------------------------------------------------------

require 'testup/testcase'
require_relative '../lib/test_utilities'

require 'tt_truebend/helpers/entity_visibility'

module TT::Plugins::TrueBend
  module Tests
    class TC_EntityVisibility < TestUp::TestCase

      include TrueBendTestUtilities

      # A model of a SketchUp version before 2020, which can't report the
      # visibility of an entity.
      ModelWithoutVisibilityQuery = Struct.new(:active_path)

      def setup
        start_with_empty_model
      end

      def teardown
        # ...
      end


      # @param [Sketchup::Entities] entities
      # @param [Length] y SketchUp merges edges that are added at the same
      #   position.
      # @return [Sketchup::Edge]
      def add_edge(entities, y = 0.mm)
        entities.add_line(Geom::Point3d.new(0, y, 0), Geom::Point3d.new(10.mm, y, 0))
      end

      # @param [Sketchup::Entities] entities
      # @return [Array(Sketchup::Edge, Sketchup::Group)] An edge and the new
      #   group it is in.
      def add_nested_edge(entities)
        nested = entities.add_group
        [add_edge(nested.entities), nested]
      end

      # @return [Sketchup::Layer] A tag that is hidden.
      def add_hidden_tag
        tag = Sketchup.active_model.layers.add('Hidden')
        tag.visible = false
        tag
      end

      # @return [Sketchup::Layer] A visible tag in a tag folder that is hidden.
      def add_tag_in_hidden_folder
        layers = Sketchup.active_model.layers
        skip('Needs tag folders.') unless layers.respond_to?(:add_folder)
        tag = layers.add('In Folder')
        folder = layers.add_folder('Hidden')
        folder.add_layer(tag)
        folder.visible = false
        assert(tag.visible?, 'The tag itself is visible')
        tag
      end

      # @return [EntityVisibility] One that asks SketchUp.
      def visibility
        model = Sketchup.active_model
        skip('Needs SketchUp 2020.') unless model.respond_to?(:drawing_element_visible?)
        EntityVisibility.new(model)
      end

      # @return [EntityVisibility] One for a SketchUp version before 2020.
      def visibility_without_query
        EntityVisibility.new(ModelWithoutVisibilityQuery.new(nil))
      end


      def test_visible_for_an_edge_and_a_face_that_sketchup_shows
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        face = group.entities.add_face(ORIGIN, [10.mm, 0, 10.mm], [0, 0, 10.mm])
        nested_edge, nested = add_nested_edge(group.entities)

        assert(visibility.visible?(edge, [group]), 'Edge')
        assert(visibility.visible?(face, [group]), 'Face')
        assert(visibility.visible?(nested_edge, [group, nested]), 'Nested edge')
      end

      def test_not_visible_for_a_hidden_edge
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        edge.hidden = true

        refute(visibility.visible?(edge, [group]))
      end

      def test_not_visible_for_an_edge_with_a_hidden_tag
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        edge.layer = add_hidden_tag

        refute(visibility.visible?(edge, [group]))
      end

      def test_not_visible_for_an_edge_in_a_hidden_instance
        group = Sketchup.active_model.entities.add_group
        edge, nested = add_nested_edge(group.entities)
        nested.hidden = true

        refute(visibility.visible?(edge, [group, nested]))
      end

      def test_not_visible_for_an_edge_in_an_instance_with_a_hidden_tag
        group = Sketchup.active_model.entities.add_group
        edge, nested = add_nested_edge(group.entities)
        nested.layer = add_hidden_tag

        refute(visibility.visible?(edge, [group, nested]))
      end

      # A tag can be visible while a folder it is in is hidden.
      def test_not_visible_for_what_a_hidden_tag_folder_hides
        tag = add_tag_in_hidden_folder
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        edge.layer = tag
        nested_edge, nested = add_nested_edge(group.entities)
        nested.layer = tag

        refute(visibility.visible?(edge, [group]), 'Edge with the tag')
        refute(visibility.visible?(nested_edge, [group, nested]), 'Instance with the tag')
      end

      def test_visible_for_a_hidden_edge_when_the_view_shows_hidden_geometry
        options = Sketchup.active_model.rendering_options
        option = 'DrawHiddenGeometry'
        skip("Needs the \"#{option}\" option.") unless options.keys.include?(option)
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        edge.hidden = true
        shown = options[option]
        options[option] = true

        assert(visibility.visible?(edge, [group]))
      ensure
        options[option] = shown unless shown.nil?
      end

      def test_visible_follows_changes_made_since_the_previous_call
        group = Sketchup.active_model.entities.add_group
        edge, nested = add_nested_edge(group.entities)
        entity_visibility = visibility
        assert(entity_visibility.visible?(edge, [group, nested]), 'Before')

        nested.hidden = true

        refute(entity_visibility.visible?(edge, [group, nested]), 'After')
      end

      def test_visible_for_an_edge_in_the_instance_that_is_open
        model = Sketchup.active_model
        skip('Needs SketchUp 2020.') unless model.respond_to?(:active_path=)
        outer = model.entities.add_group
        group = outer.entities.add_group
        edge = add_edge(group.entities)
        hidden_edge = add_edge(group.entities, 20.mm)
        hidden_edge.hidden = true
        model.active_path = [outer]

        entity_visibility = visibility

        assert(entity_visibility.visible?(edge, [group]), 'Visible edge')
        refute(entity_visibility.visible?(hidden_edge, [group]), 'Hidden edge')
      ensure
        model.active_path = nil if model.respond_to?(:active_path=)
      end

      def test_without_the_query_visible_for_an_edge_that_is_not_hidden
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        nested_edge, nested = add_nested_edge(group.entities)

        assert(visibility_without_query.visible?(edge, [group]), 'Edge')
        assert(visibility_without_query.visible?(nested_edge, [group, nested]), 'Nested edge')
      end

      def test_without_the_query_not_visible_for_what_is_hidden
        hidden_tag = add_hidden_tag
        group = Sketchup.active_model.entities.add_group
        hidden_edge = add_edge(group.entities)
        hidden_edge.hidden = true
        tagged_edge = add_edge(group.entities, 20.mm)
        tagged_edge.layer = hidden_tag
        edge_in_hidden, hidden_instance = add_nested_edge(group.entities)
        hidden_instance.hidden = true
        edge_in_tagged, tagged_instance = add_nested_edge(group.entities)
        tagged_instance.layer = hidden_tag
        entity_visibility = visibility_without_query

        refute(entity_visibility.visible?(hidden_edge, [group]), 'Hidden edge')
        refute(entity_visibility.visible?(tagged_edge, [group]), 'Edge with a hidden tag')
        refute(entity_visibility.visible?(edge_in_hidden, [group, hidden_instance]),
               'Edge in a hidden instance')
        refute(entity_visibility.visible?(edge_in_tagged, [group, tagged_instance]),
               'Edge in an instance with a hidden tag')
      end

    end # class
  end # module
end # module
