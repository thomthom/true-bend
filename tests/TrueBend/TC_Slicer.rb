#-------------------------------------------------------------------------------
#
# Thomas Thomassen
# thomas[at]thomthom[dot]net
#
#-------------------------------------------------------------------------------

require 'testup/testcase'
require_relative '../lib/test_utilities'

require 'tt_truebend/gl/slicer'

module TT::Plugins::TrueBend
  module Tests
    class TC_Slicer < TestUp::TestCase

      include TrueBendTestUtilities

      def setup
        start_with_empty_model
      end

      def teardown
        # ...
      end


      # @param [Array<Numeric>] positions In millimetres.
      # @return [Slicer] A slicer with a plane perpendicular to the X axis at
      #   each position.
      def slicer_with_planes_at(*positions)
        Slicer.new(positions.map { |x| [Geom::Point3d.new(x.mm, 0, 0), X_AXIS] })
      end

      # @param [Sketchup::Entities] entities
      # @param [Numeric] y In millimetres.
      # @return [Sketchup::Edge] An edge along the X axis, 30 mm long.
      def add_edge(entities, y = 0)
        entities.add_line(Geom::Point3d.new(0, y.mm, 0), Geom::Point3d.new(30.mm, y.mm, 0))
      end

      # @param [Array<Numeric>] x_positions In millimetres.
      # @param [Numeric] y In millimetres.
      # @return [Array<Geom::Point3d>]
      def points_along_x(x_positions, y = 0)
        x_positions.map { |x| Geom::Point3d.new(x.mm, y.mm, 0) }
      end


      def test_slice_edges_gives_the_pieces_of_an_edge
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)

        sliced_edges = slicer_with_planes_at(10, 20).slice_edges(group)

        assert_equal(1, sliced_edges.size)
        sliced = sliced_edges.first
        assert_same(edge, sliced.edge)
        assert_equal([group], sliced.instances)
        assert_same_points(points_along_x([0, 10, 10, 20, 20, 30]), sliced.points)
      end

      def test_slice_edges_places_the_pieces_where_the_instance_is
        group = Sketchup.active_model.entities.add_group
        add_edge(group.entities)
        group.transformation = Geom::Transformation.translation(Geom::Vector3d.new(5.mm, 40.mm, 0))

        sliced_edges = slicer_with_planes_at(10).slice_edges(group)

        assert_same_points(points_along_x([5, 10, 10, 35], 40), sliced_edges.first.points)
      end

      def test_slice_edges_includes_the_edges_of_nested_instances
        group = Sketchup.active_model.entities.add_group
        group.transformation = Geom::Transformation.translation(Geom::Vector3d.new(5.mm, 0, 0))
        nested = group.entities.add_group
        edge = add_edge(nested.entities)
        nested.transformation = Geom::Transformation.translation(Geom::Vector3d.new(0, 40.mm, 0))

        sliced_edges = slicer_with_planes_at(10).slice_edges(group)

        assert_equal(1, sliced_edges.size)
        sliced = sliced_edges.first
        assert_same(edge, sliced.edge)
        assert_equal([group, nested], sliced.instances)
        assert_same_points(points_along_x([5, 10, 10, 35], 40), sliced.points)
      end

      # What SketchUp shows can change while the sliced edges are kept.
      def test_slice_edges_includes_the_edges_that_sketchup_hides
        model = Sketchup.active_model
        hidden_tag = model.layers.add('Hidden')
        hidden_tag.visible = false
        group = model.entities.add_group
        visible = add_edge(group.entities)
        hidden = add_edge(group.entities, 10)
        hidden.hidden = true
        tagged = add_edge(group.entities, 20)
        tagged.layer = hidden_tag
        nested = group.entities.add_group
        in_hidden_instance = add_edge(nested.entities, 30)
        nested.hidden = true

        sliced_edges = slicer_with_planes_at(10).slice_edges(group)

        expected = [visible, hidden, tagged, in_hidden_instance]
        assert_equal(expected.sort_by(&:entityID), sliced_edges.map(&:edge).sort_by(&:entityID))
        sliced_edges.each { |sliced| assert_equal(4, sliced.points.size) }
      end

      # SketchUp shows soft edges when the view shows hidden geometry.
      def test_slice_edges_includes_soft_edges
        group = Sketchup.active_model.entities.add_group
        edge = add_edge(group.entities)
        soft = add_edge(group.entities, 10)
        soft.soft = true

        sliced_edges = slicer_with_planes_at(10).slice_edges(group)

        assert_equal([edge, soft].sort_by(&:entityID), sliced_edges.map(&:edge).sort_by(&:entityID))
      end

      def test_slice_edges_does_not_change_the_model
        group = create_solid(BendAxes::X)
        before = group.entities.size

        slicer_with_planes_at(10, 20).slice_edges(group)

        assert_equal(before, group.entities.size)
      end

    end # class
  end # module
end # module
