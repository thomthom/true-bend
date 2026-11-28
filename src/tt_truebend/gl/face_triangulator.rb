require 'tt_truebend/gl/preview_triangle'
require 'tt_truebend/helpers/instance'

module TT::Plugins::TrueBend
  # Converts the faces of an instance to the triangles of the preview of the
  # bend.
  #
  # The geometry and the appearance are found in separate steps. The geometry
  # only changes with the model, so the caller can keep it between redraws.
  # The visibility and the colours can change at any time.
  class FaceTriangulator

    include InstanceHelper

    # The `Sketchup::Face#mesh` flag for a mesh with vertex normals. Older
    # SketchUp versions have no constant for it.
    MESH_NORMALS = if defined?(Geom::PolygonMesh::MESH_NORMALS)
                     Geom::PolygonMesh::MESH_NORMALS
                   else
                     4
                   end

    # The triangles of one face.
    class TriangulatedFace

      # @return [Sketchup::Face]
      attr_reader :face

      # @return [Array<Sketchup::ComponentInstance, Sketchup::Group>] The
      #   instance that was triangulated, followed by the nested instances
      #   that lead to the face.
      attr_reader :instances

      # @return [Array<Array(PreviewVertex, PreviewVertex, PreviewVertex)>]
      attr_reader :triangles

      # @param [Sketchup::Face] face
      # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
      # @param [Array<Array(PreviewVertex, PreviewVertex, PreviewVertex)>] triangles
      def initialize(face, instances, triangles)
        @face = face
        @instances = instances
        @triangles = triangles
      end

    end # class

    # Triangulates every face of the instance and of the instances nested in
    # it, whether SketchUp shows the face or not.
    #
    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    # @param [Geom::Transformation] transformation Converts the coordinates
    #   the instance is placed in to the coordinates of the triangles.
    # @return [Array<TriangulatedFace>]
    def triangulate(instance, transformation = IDENTITY)
      faces = []
      add_instance(faces, [instance], transformation)
      faces
    end

    # Splits the triangles along planes that are perpendicular to the X axis,
    # so that no triangle crosses a plane.
    #
    # @param [Array<TriangulatedFace>] faces
    # @param [Array<Length, Float>] plane_positions The X coordinates of the
    #   planes, in ascending order.
    # @return [Array<TriangulatedFace>]
    def slice(faces, plane_positions)
      # A `Length` is compared with SketchUp's tolerance when it is the
      # receiver of the comparison. A plane that only touches a triangle then
      # doesn't split it.
      plane_positions = plane_positions.map(&:to_l)
      faces.map { |face|
        sliced = []
        face.triangles.each { |triangle| add_sliced_triangle(sliced, triangle, plane_positions) }
        TriangulatedFace.new(face.face, face.instances, sliced)
      }
    end

    # Gives the triangles of the faces that SketchUp shows the colours of
    # their face. It relies on `Sketchup::Model#drawing_element_visible?`,
    # which was added in SketchUp 2020.
    #
    # @param [Array<TriangulatedFace>] faces
    # @param [FaceColors] face_colors
    # @return [Array<PreviewTriangle>]
    def visible_triangles(faces, face_colors)
      return [] if faces.empty?

      model = faces.first.face.model
      active_path = model.active_path || []
      # The faces of one instance share their `instances` Array.
      face_paths = {}.compare_by_identity
      inherited = {}.compare_by_identity
      triangles = []
      faces.each { |face|
        instances = face.instances
        # Only faces are tested, because the method raises for a path that
        # ends in an instance before SketchUp 2026. A face in a hidden
        # instance is reported as not visible.
        face_path = (face_paths[instances] ||= active_path + instances + [nil])
        face_path[-1] = face.face
        # rubocop:disable-next SketchupSuggestions/Compatibility
        next unless model.drawing_element_visible?(face_path)

        inherited[instances] ||= instances.inject(nil) { |outer, instance|
          face_colors.inherit(instance, outer)
        }
        front_color, back_color = face_colors.colors_of(face.face, inherited[instances])
        face.triangles.each { |vertices|
          triangles << PreviewTriangle.new(vertices, front_color, back_color)
        }
      }
      triangles
    end

    private

    # @param [Array<TriangulatedFace>] faces The faces of the instance are
    #   appended to this.
    # @param [Array<Sketchup::ComponentInstance, Sketchup::Group>] instances
    #   The instance, preceded by the instances it is nested in.
    # @param [Geom::Transformation] transformation Converts the coordinates
    #   the instance is placed in to the coordinates of the triangles.
    def add_instance(faces, instances, transformation)
      instance = instances.last
      transformation *= instance.transformation
      definition(instance).entities.each { |entity|
        if entity.is_a?(Sketchup::Face)
          faces << TriangulatedFace.new(entity, instances, face_triangles(entity, transformation))
        elsif instance?(entity)
          add_instance(faces, instances + [entity], transformation)
        end
      }
    end

    # @param [Sketchup::Face] face
    # @param [Geom::Transformation] transformation
    # @return [Array<Array(PreviewVertex, PreviewVertex, PreviewVertex)>]
    def face_triangles(face, transformation)
      mesh = face.mesh(MESH_NORMALS)
      # This keeps the normals perpendicular to the faces, also when the
      # transformation scales non-uniformly or mirrors.
      mesh.transform!(transformation)
      vertices = mesh.points.each_with_index.map { |point, index|
        # Mesh indices start at 1.
        PreviewVertex.from_geom(point, mesh.normal_at(index + 1))
      }
      mesh.polygons.map { |polygon|
        # A negative index marks an edge of the polygon as hidden.
        polygon.map { |index| vertices[index.abs - 1] }
      }
    end

    # @param [Array<Array(PreviewVertex, PreviewVertex, PreviewVertex)>] sliced
    #   The parts of the triangle are appended to this.
    # @param [Array(PreviewVertex, PreviewVertex, PreviewVertex)] triangle
    # @param [Array<Length>] plane_positions
    def add_sliced_triangle(sliced, triangle, plane_positions)
      polygon = triangle
      x_min, x_max = polygon.map(&:x).minmax
      index = plane_positions.bsearch_index { |plane_x| plane_x > x_min }
      while index && index < plane_positions.size && plane_positions[index] < x_max
        before, polygon = split(polygon, plane_positions[index])
        add_triangle_fan(sliced, before)
        index += 1
      end
      add_triangle_fan(sliced, polygon)
    end

    # Splits a convex polygon along a plane that is perpendicular to the X
    # axis.
    #
    # @param [Array<PreviewVertex>] polygon
    # @param [Length] plane_x The X coordinate of the plane.
    # @return [Array(Array<PreviewVertex>, Array<PreviewVertex>)] The part of
    #   the polygon before the plane and the part after it, along the X axis.
    #   A part has fewer than three vertices when the polygon doesn't cross
    #   the plane.
    def split(polygon, plane_x)
      before = []
      after = []
      polygon.each_with_index { |vertex, index|
        next_vertex = polygon[(index + 1) % polygon.size]
        offset = vertex.x - plane_x
        next_offset = next_vertex.x - plane_x
        before << vertex if offset <= 0.0
        after << vertex if offset >= 0.0
        edge_crosses_plane = offset * next_offset < 0.0
        next unless edge_crosses_plane

        crossing = vertex.interpolate(next_vertex, offset / (offset - next_offset))
        before << crossing
        after << crossing
      }
      [before, after]
    end

    # Triangulates a convex polygon as a triangle fan.
    #
    # @param [Array<Array(PreviewVertex, PreviewVertex, PreviewVertex)>] triangles
    #   The triangles of the polygon are appended to this.
    # @param [Array<PreviewVertex>] polygon
    def add_triangle_fan(triangles, polygon)
      polygon.drop(1).each_cons(2) { |second, third|
        triangles << [polygon.first, second, third]
      }
    end

  end # class
end # module
