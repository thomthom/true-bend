require 'tt_truebend/geom/segment'
require 'tt_truebend/helpers/instance'


module TT::Plugins::TrueBend
  class Slicer

    include InstanceHelper

    # The pieces that the planes slice one edge into.
    class SlicedEdge

      # @return [Sketchup::Edge]
      attr_reader :edge

      # @return [Array<Sketchup::ComponentInstance, Sketchup::Group>] The
      #   instance that was sliced, followed by the nested instances that
      #   lead to the edge.
      attr_reader :instances

      # @return [Array<Geom::Point3d>] The start and the end of each piece.
      attr_reader :points

      # @param [Sketchup::Edge] edge
      # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
      # @param [Array<Geom::Point3d>] points
      def initialize(edge, instances, points)
        @edge = edge
        @instances = instances
        @points = points
      end

    end # class

    def initialize(planes = [])
      @planes = planes
    end

    # The planes should be in world coordinates.
    def add_plane(plane)
      @planes << plane
    end

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    #
    # @yield [edge]
    #   @yieldparam [Sketchup::Edge] edge
    def slice(instance, &block)
      entities = definition(instance).entities

      # The slicing group is created as a sibling to the instance being sliced.
      # Don't want to create it inside the instance being sliced as it should
      # not intersect itself.
      # `instance.parent` will be either `Model` or `ComponentDefinition`.
      slice_group = instance.parent.entities.add_group

      # Create faces slicing through the instance. The faces are made large
      # enough to fully intersect the instance.
      bounds = BoundingBoxWidget.new(instance)
      n = bounds.diagonal
      w = bounds.diagonal * 3
      quad = [
        Geom::Point3d.new(-n,     -n,     0),
        Geom::Point3d.new(-n + w, -n,     0),
        Geom::Point3d.new(-n + w, -n + w, 0),
        Geom::Point3d.new(-n,     -n + w, 0),
      ]
      @planes.each { |plane|
        plane_origin = plane[0]
        plane_normal = plane[1]
        tr = Geom::Transformation.new(plane_origin, plane_normal)
        points = quad.map { |pt| pt.transform(tr) }
        slice_group.entities.add_face(points)
      }

      # Intersect the entities in the instance with the slicing planes.
      transformation = instance.transformation
      plane_entities = slice_group.entities
      intersect_planes(entities, transformation, plane_entities, &block)

      slice_group.erase!
    end

    # Slices the edges of the instance and of the instances nested in it,
    # whether SketchUp shows the edge or not. It doesn't change the model.
    #
    # Soft edges are left out. SketchUp only shows them when the view shows
    # hidden geometry.
    #
    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @return [Array<SlicedEdge>] In the coordinates the instance is placed
    #   in.
    def slice_edges(instance)
      sliced_edges = []
      add_sliced_edges(sliced_edges, [instance], IDENTITY)
      sliced_edges
    end

    private

    # @param [Array<SlicedEdge>] sliced_edges The edges of the instance are
    #   appended to this.
    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    #   The instance, preceded by the instances it is nested in.
    # @param [Geom::Transformation] transformation Converts the coordinates
    #   the instance is placed in to the coordinates of the sliced edges.
    def add_sliced_edges(sliced_edges, instances, transformation)
      instance = instances.last
      transformation *= instance.transformation
      definition(instance).entities.each { |entity|
        if entity.is_a?(Sketchup::Edge)
          next if entity.soft?

          segment = Segment.new(entity.start.position, entity.end.position)
          segment.transform!(transformation)
          points = slice_segments([segment], @planes).flat_map(&:points)
          sliced_edges << SlicedEdge.new(entity, instances, points)
        elsif instance?(entity)
          add_sliced_edges(sliced_edges, instances + [entity], transformation)
        end
      }
    end

    # @param [Sketchup::Entities] entities
    # @param [Geom::Transformation] transformation
    # @param [Array<Sketchup::Entity>] plane_entities
    #
    # @yield [edge]
    #   @yieldparam [Sketchup::Edge] edge
    def intersect_planes(entities, transformation, plane_entities, &block)
      # The new edges from the intersection is created in a temporary group so
      # it is possible to apply various properties to them. If the edges are
      # created directly in the definition then its not possible to determine
      # which are the intersecting edges and which were created as a result of
      # splitting an existing edge.
      temp = entities.add_group
      entities.intersect_with(
          false, # recurse - must be off for desired result.
          transformation,
          temp.entities, # target Entities collection
          transformation,
          false, # hidden
          plane_entities.to_a # Array of entities to intersect `entities` with.
      )
      temp.entities.grep(Sketchup::Edge, &block)
      temp.explode
      # Child instances:
      # The `recurse` parameter of `intersect_with` doesn't yield correct.
      # result. Undesired additional edges appear.
      # Instead we recurse manually.
      entities.each { |entity|
        next unless instance?(entity)

        entity.make_unique
        ents = definition(entity).entities
        tr = transformation * entity.transformation
        intersect_planes(ents, tr, plane_entities, &block)
      }
      nil
    end

    def slice_segments(segments, planes)
      result = []
      stack = segments.dup
      planes.each { |plane|
        result = []
        stack.each { |segment|
          result.concat(segment.split(plane))
        }
        stack = result
      }
      result
    end

  end # class
end # module
