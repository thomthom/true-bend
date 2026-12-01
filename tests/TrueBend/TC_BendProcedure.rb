#-------------------------------------------------------------------------------
#
# Thomas Thomassen
# thomas[at]thomthom[dot]net
#
#-------------------------------------------------------------------------------

require 'json'

require 'testup/testcase'
require_relative '../lib/test_utilities'

require 'tt_truebend/bend_procedure'

module TT::Plugins::TrueBend
  module Tests
    # The procedure that generates the geometry of a bent procedural
    # component. Procedural components were added in SketchUp 2027.
    class TC_BendProcedure < TestUp::TestCase

      include TrueBendTestUtilities

      # The values of the `axis` parameter, by axis index.
      AXIS_PARAMETERS = %w[x y z].freeze

      # The values of the face parameters.
      FACE_PARAMETERS = {
        BendAxes::FRONT => 'front',
        BendAxes::RIGHT => 'right',
        BendAxes::TOP   => 'top',
      }.freeze

      # A bend of the test solid along its red axis, towards its front.
      PARAMETERS = {
        angle:       60.degrees,
        axis:        'x',
        face_x:      'front',
        face_y:      'right',
        face_z:      'front',
        segments:    SUBDIVISIONS,
        segmented:   true,
        soft_smooth: true,
      }.freeze

      def setup
        skip('Procedural components need SketchUp 2027 or later.') unless defined?(BendProcedure)
        start_with_empty_model
      end


      # @param [Sketchup::Group] group
      # @param [Hash] parameters Replaces the matching ones in `PARAMETERS`.
      # @return [Sketchup::ComponentDefinition] The definition of the
      #   component the group was converted to, with the procedure attached.
      def bend_as_component(group, parameters = {})
        definition = group.to_component.definition
        definition.attach_procedure(BendProcedure.registered, PARAMETERS.merge(parameters))
        definition
      end

      # @param [Sketchup::Entities] entities
      # @return [Array<Geom::Point3d>]
      def positions(entities)
        entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq.map(&:position)
      end

      # @param [Sketchup::ComponentDefinition] definition
      # @param [Hash] parameters Replaces the matching ones the definition has.
      def change_parameters(definition, parameters)
        definition.set_procedure_parameters(definition.get_procedure_parameters.merge(parameters))
      end

      # Bends the test solid with the procedure and checks every vertex of the
      # output against where a true circular bend puts it.
      #
      # @param [Integer] axis The axis to bend along.
      # @param [Integer] face_index Which of the faces the solid can bend
      #   towards along that axis.
      # @param [Boolean] towards Whether to bend towards or away from that face.
      def assert_output_is_a_true_bend(axis, face_index, towards)
        group = create_solid(axis)
        axes = BendAxes.along(group, axis)[face_index]
        centre_direction = towards ? axes.normal : axes.normal.reverse
        expected = true_bend(sliced_solid_points(axis), axes.segment.points, centre_direction,
                             60.degrees)

        parameters = { axis: AXIS_PARAMETERS[axis], angle: towards ? 60.degrees : -60.degrees }
        face = FACE_PARAMETERS[BendAxes::FACES[axis][face_index]]
        parameters[:"face_#{AXIS_PARAMETERS[axis]}"] = face
        definition = bend_as_component(group, parameters)

        assert_same_points(expected, positions(definition.entities))
      end

      BendAxes::FACES.each_with_index { |faces, axis|
        faces.each_with_index { |face, face_index|
          [true, false].each { |towards|
            name = "test_output_along_#{AXIS_NAMES[axis]}_" \
                   "#{towards ? 'towards' : 'away_from'}_#{FACE_NAMES[face]}_is_a_true_bend"
            define_method(name) {
              assert_output_is_a_true_bend(axis, face_index, towards)
            }
          }
        }
      }

      def test_attach_keeps_the_geometry_as_the_source
        definition = bend_as_component(create_solid(BendAxes::X))

        assert(definition.procedural?)
        assert_same_points(solid_corners(BendAxes::X), positions(definition.control_entities))
      end

      def test_output_contains_only_the_bent_geometry
        definition = bend_as_component(create_solid(BendAxes::X))

        assert_empty(definition.entities.grep(Sketchup::Group))
        assert_equal(definition.instances, Sketchup.active_model.entities.to_a)
      end

      def test_changing_the_angle_bends_the_source_again
        group = create_solid(BendAxes::X)
        axes = BendAxes.along(group, BendAxes::X).first
        expected = true_bend(sliced_solid_points(BendAxes::X), axes.segment.points, axes.normal,
                             90.degrees)
        definition = bend_as_component(group)

        change_parameters(definition, angle: 90.degrees)

        assert_same_points(expected, positions(definition.entities))
      end

      def test_changing_the_segments_slices_the_source_again
        group = create_solid(BendAxes::X)
        axes = BendAxes.along(group, BendAxes::X).first
        expected = true_bend(sliced_solid_points(BendAxes::X, 4), axes.segment.points,
                             axes.normal, 60.degrees)
        definition = bend_as_component(group)

        change_parameters(definition, segments: 4)

        assert_same_points(expected, positions(definition.entities))
      end

      def test_angle_of_zero_leaves_the_output_unbent
        definition = bend_as_component(create_solid(BendAxes::X), angle: 0.0)

        assert_same_points(solid_corners(BendAxes::X), positions(definition.entities))
      end

      def test_angle_beyond_a_full_circle_bends_a_full_circle
        full_circle = bend_as_component(create_solid(BendAxes::X), angle: 360.degrees)

        definition = bend_as_component(create_solid(BendAxes::X), angle: 400.degrees)

        assert_same_points(positions(full_circle.entities), positions(definition.entities))
      end

      def test_very_large_angle_bends_a_full_circle
        full_circle = bend_as_component(create_solid(BendAxes::X), angle: 360.degrees)

        definition = bend_as_component(create_solid(BendAxes::X), angle: 1.0e308)

        assert_same_points(positions(full_circle.entities), positions(definition.entities))
      end

      def test_negative_angle_beyond_a_full_circle_bends_a_full_circle_the_other_way
        full_circle = bend_as_component(create_solid(BendAxes::X), angle: -360.degrees)

        definition = bend_as_component(create_solid(BendAxes::X), angle: -400.degrees)

        assert_same_points(positions(full_circle.entities), positions(definition.entities))
      end

      def test_not_segmented_puts_every_vertex_on_the_arc
        axis = BendAxes::X
        group = create_solid(axis)
        add_edge_loop(group, axis, 0.4)
        axes = BendAxes.along(group, axis).first
        original = sliced_solid_points(axis, 4) + solid_section(axis, 0.4)
        expected = true_bend(original, axes.segment.points, axes.normal, 60.degrees)

        definition = bend_as_component(group, segments: 4, segmented: false)

        assert_same_points(expected, positions(definition.entities))
      end

      def test_soft_smooth_softens_the_edges_from_slicing
        group = create_solid(BendAxes::X, tapered: false)

        definition = bend_as_component(group, segmented: true, soft_smooth: true)

        edges = definition.entities.grep(Sketchup::Edge)
        soft = edges.select { |edge| edge.soft? && edge.smooth? }
        # The planes at the ends of the solid don't cut it, so each of the
        # others adds an edge to each of the four sides.
        assert_equal((SUBDIVISIONS - 1) * 4, soft.size)
        assert_equal(8 + (SUBDIVISIONS * 4), (edges - soft).size, 'Edges of the solid')
      end

      def test_segmented_without_soft_smooth_leaves_the_edges_from_slicing_hard
        group = create_solid(BendAxes::X, tapered: false)

        definition = bend_as_component(group, segmented: true, soft_smooth: false)

        edges = definition.entities.grep(Sketchup::Edge)
        assert_equal(8 + (SUBDIVISIONS * 4) + ((SUBDIVISIONS - 1) * 4), edges.size)
        assert_empty(edges.select { |edge| edge.soft? || edge.smooth? })
      end

      def test_nested_component_is_bent_in_the_output_and_not_in_the_source
        axis = BendAxes::X
        placement = Geom::Transformation.translation(Geom::Vector3d.new(3, 4, 5)) *
                    Geom::Transformation.rotation(ORIGIN, X_AXIS, 90.degrees)
        parent = Sketchup.active_model.entities.add_group
        child = create_solid(axis, placement, entities: parent.entities).to_component
        child_definition = child.definition
        axes = BendAxes.along(parent, axis).first
        original = sliced_solid_points(axis).map { |point| point.transform(placement) }
        expected = true_bend(original, axes.segment.points, axes.normal, 60.degrees)

        definition = bend_as_component(parent)

        bent_child = definition.entities.grep(Sketchup::ComponentInstance).first
        actual = positions(bent_child.definition.entities).map { |point|
          point.transform(bent_child.transformation)
        }
        assert_same_points(expected, actual)
        source_child = definition.control_entities.grep(Sketchup::ComponentInstance).first
        assert_equal(child_definition, source_child.definition)
        assert_same_points(solid_corners(axis), positions(child_definition.entities))
      end

      # @param [Sketchup::Entities] entities
      # @param [Geom::Transformation] transformation
      # @return [Array<Geom::Point3d>] The positions of the vertices in the
      #   entities and in the instances nested in them.
      def nested_positions(entities, transformation = IDENTITY)
        nested = entities.grep(Sketchup::Group) + entities.grep(Sketchup::ComponentInstance)
        own = positions(entities).map { |point| point.transform(transformation) }
        own + nested.flat_map { |instance|
          nested_positions(instance.definition.entities, transformation * instance.transformation)
        }
      end

      def test_procedural_component_in_the_source_is_bent_as_a_plain_component
        entities = Sketchup.active_model.entities
        plain = create_follow_me_component
        plain.definition.make_non_procedural(:keep_output)
        expected = nested_positions(bend_as_component(entities.add_group(plain)).entities)

        definition = bend_as_component(entities.add_group(create_follow_me_component))

        source = definition.control_entities.grep(Sketchup::ComponentInstance).first.definition
        copy = definition.entities.grep(Sketchup::ComponentInstance).first.definition
        assert(source.procedural?, 'Source')
        refute(copy.procedural?, 'Output')
        assert_same_points(expected, nested_positions(definition.entities))
      end

      def test_angle_of_zero_keeps_the_procedure_of_a_component_in_the_source
        follow_me = create_follow_me_component
        follow_me_definition = follow_me.definition
        group = Sketchup.active_model.entities.add_group(follow_me)

        bend_as_component(group, angle: 0.0)

        assert(follow_me_definition.procedural?)
      end

      # @return [Sketchup::Group] A group that contains two instances of a
      #   component of the test solid, next to each other.
      def create_group_of_components
        group = Sketchup.active_model.entities.add_group
        child = create_solid(BendAxes::X, entities: group.entities).to_component
        beside = Geom::Transformation.translation(Geom::Vector3d.new(0, 300.mm, 0))
        group.entities.add_instance(child.definition, beside)
        group
      end

      # @param [Sketchup::Entities] entities
      # @return [Array<Sketchup::ComponentDefinition>]
      def nested_definitions(entities)
        entities.grep(Sketchup::ComponentInstance).map(&:definition)
      end

      def test_generating_again_leaves_no_unused_definitions
        definition = bend_as_component(create_group_of_components)
        definitions = Sketchup.active_model.definitions
        # SketchUp removes the definitions of erased groups by itself, some
        # time after they are erased.
        component_count = definitions.count { |nested| !nested.group? }

        [30, 40, 50].each { |degrees| change_parameters(definition, angle: degrees.degrees) }

        assert_empty(definitions.select { |nested| nested.instances.empty? }.map(&:name))
        assert_equal(component_count, definitions.count { |nested| !nested.group? })
      end

      def test_generating_again_keeps_the_definitions_of_the_source
        group = create_group_of_components
        child_definition = nested_definitions(group.entities).first
        far_away = Geom::Transformation.translation(Geom::Vector3d.new(0, 0, 5000.mm))
        elsewhere = Sketchup.active_model.entities.add_instance(child_definition, far_away)
        definition = bend_as_component(group)

        change_parameters(definition, angle: 30.degrees)

        assert(child_definition.valid?)
        assert(elsewhere.valid?)
        assert_equal([child_definition] * 2, nested_definitions(definition.control_entities))
        assert_same_points(solid_corners(BendAxes::X), positions(child_definition.entities))
      end

      # Without a bend the instances in the output are not made unique, and
      # are instances of the definitions that the source uses.
      def test_generating_again_after_no_bend_keeps_the_definitions_of_the_source
        group = create_group_of_components
        child_definition = nested_definitions(group.entities).first
        definition = bend_as_component(group, angle: 0.0)

        change_parameters(definition, angle: 30.degrees)

        assert(child_definition.valid?)
        assert_equal([child_definition] * 2, nested_definitions(definition.control_entities))
      end

      def test_generating_again_keeps_definitions_that_a_unique_copy_uses
        definition = bend_as_component(create_group_of_components)
        beside = Geom::Transformation.translation(Geom::Vector3d.new(0, 2000.mm, 0))
        copy = Sketchup.active_model.entities.add_instance(definition, beside).make_unique
        copy_definitions = nested_definitions(copy.definition.entities)

        change_parameters(definition, angle: 30.degrees)

        assert_equal(2, copy_definitions.size)
        assert(copy_definitions.all?(&:valid?), 'Definitions in the output of the copy')
        assert_equal(copy_definitions, nested_definitions(copy.definition.entities))
      end

      INVALID_PARAMETERS = {
        'an_angle_that_is_not_a_number' => { angle: 'much' },
        'an_unknown_axis' => { axis: 'w' },
        'an_unknown_face' => { face_x: 'left' },
        'a_face_the_axis_runs_through' => { face_x: 'right' },
        'a_face_that_an_axis_not_bent_along_runs_through' => { face_y: 'front' },
        'a_single_segment' => { segments: 1 },
        'a_fraction_of_a_segment' => { segments: 2.5 },
        'more_segments_than_the_limit' => { segments: 1000 },
        'segmented_that_is_not_a_boolean' => { segmented: 'yes' },
        'soft_smooth_that_is_not_boolean' => { soft_smooth: 1 },
      }.freeze

      INVALID_PARAMETERS.each { |description, parameters|
        define_method("test_attach_refuses_#{description}") {
          definition = create_solid(BendAxes::X).to_component.definition

          assert_raises(ArgumentError) {
            definition.attach_procedure(BendProcedure.registered, PARAMETERS.merge(parameters))
          }
          refute(definition.procedural?)
        }
      }

      def test_attach_refuses_missing_parameters
        definition = create_solid(BendAxes::X).to_component.definition
        parameters = PARAMETERS.reject { |name, _value| name == :segments }

        assert_raises(ArgumentError) {
          definition.attach_procedure(BendProcedure.registered, parameters)
        }
        refute(definition.procedural?)
      end

      def test_source_without_length_along_the_axis_is_left_unbent
        group = create_flat_instance(BendAxes::X)
        source = positions(group.entities)

        definition = bend_as_component(group)

        assert(definition.procedural?)
        assert_same_points(source, positions(definition.entities))
      end

      def test_changing_to_an_axis_without_length_leaves_the_output_unbent
        group = create_flat_instance(BendAxes::X)
        source = positions(group.entities)
        definition = bend_as_component(group, axis: 'y')
        assert_operator(positions(definition.entities).size, :>, source.size, 'Bent along green')

        change_parameters(definition, axis: 'x')

        assert_equal('x', definition.get_procedure_parameters[:axis])
        assert_same_points(source, positions(definition.entities))
      end

      def test_refused_parameters_leave_the_bend_as_it_was
        definition = bend_as_component(create_solid(BendAxes::X))
        bent = positions(definition.entities)

        assert_raises(ArgumentError) {
          change_parameters(definition, segments: 1)
        }

        assert_equal(SUBDIVISIONS, definition.get_procedure_parameters[:segments])
        assert_same_points(bent, positions(definition.entities))
      end

      def test_validate_describes_what_is_wrong
        definition = create_solid(BendAxes::X).to_component.definition

        result = BendProcedure.registered.validate(
            model:            Sketchup.active_model,
            control_entities: definition.entities,
            parameters:       PARAMETERS.merge(segments: 1)
        )

        assert_kind_of(Array, result)
        assert_equal(1, result.size)
        assert_equal('The number of segments must be a whole number from 2 to 999.',
                     result.first[:description])
        refute_empty(result.first[:title])
      end

      def test_validate_accepts_a_bend_that_can_be_made
        definition = create_solid(BendAxes::X).to_component.definition

        result = BendProcedure.registered.validate(
            model:            Sketchup.active_model,
            control_entities: definition.entities,
            parameters:       PARAMETERS
        )

        assert_equal(true, result)
      end

      def test_validate_accepts_a_full_circle_and_the_most_segments
        definition = create_solid(BendAxes::X).to_component.definition

        results = [360.degrees, -360.degrees].map { |angle|
          BendProcedure.registered.validate(
              model:            Sketchup.active_model,
              control_entities: definition.entities,
              parameters:       PARAMETERS.merge(angle: angle, segments: 999)
          )
        }

        assert_equal([true, true], results)
      end

      def test_declared_widgets_are_parameters_of_the_bend
        json = BendProcedure.registered.declare_params_and_ui(model: Sketchup.active_model)

        widgets = ::JSON.parse(json)
        assert_equal(%w[angle axis face_x face_y face_z segments segmented soft_smooth],
                     widgets.keys)
        assert_empty(widgets.keys - PARAMETERS.keys.map(&:to_s))
        assert_equal([['x', 'Red Axis'], ['y', 'Green Axis'], ['z', 'Blue Axis']],
                     widgets['axis']['options'])
        faces = {
          'face_x' => %w[front top],
          'face_y' => %w[right top],
          'face_z' => %w[front right],
        }
        faces.each { |parameter, names|
          options = names.map { |name| [name, name.capitalize] }
          assert_equal(options, widgets[parameter]['options'], parameter)
        }
        assert_equal(%w[text angle], widgets['angle'].values_at('widgetType', 'valueType'))
        assert_equal(%w[text int], widgets['segments'].values_at('widgetType', 'valueType'))
        assert_equal([2, 999], widgets['segments'].values_at('minValue', 'maxValue'))
        assert_equal('checkbox', widgets['segmented']['widgetType'])
        assert_equal('checkbox', widgets['soft_smooth']['widgetType'])
        widgets.each { |name, widget| refute_empty(widget['label'].to_s, name) }
      end

      def test_soft_smooth_widget_is_disabled_unless_segmented
        procedure = BendProcedure.registered

        segmented = procedure.get_widget_states(
            model:      Sketchup.active_model,
            parameters: PARAMETERS.merge(segmented: true)
        )
        not_segmented = procedure.get_widget_states(
            model:      Sketchup.active_model,
            parameters: PARAMETERS.merge(segmented: false)
        )

        assert_equal({ enabled: true }, segmented['soft_smooth'])
        assert_equal({ enabled: false }, not_segmented['soft_smooth'])
      end

      def test_only_the_faces_of_the_axis_that_is_bent_along_can_be_chosen
        procedure = BendProcedure.registered

        states = procedure.get_widget_states(
            model:      Sketchup.active_model,
            parameters: PARAMETERS.merge(axis: 'y')
        )

        assert_equal([{ visible: false }, { visible: true }, { visible: false }],
                     states.values_at('face_x', 'face_y', 'face_z'))
      end

      def test_changing_the_axis_bends_towards_the_face_chosen_for_that_axis
        expected = bend_as_component(create_solid(BendAxes::X), axis: 'z', face_z: 'right')
        definition = bend_as_component(create_solid(BendAxes::X), face_z: 'right')

        change_parameters(definition, axis: 'z')

        assert_same_points(positions(expected.entities), positions(definition.entities))
      end

      def test_generates_a_definition_that_it_has_bent
        group = create_solid(BendAxes::X)
        axes = BendAxes.along(group, BendAxes::X).first
        bender = Bender.new(group, axes.segment, axes.normal)
        bender.bend_by_angle(60.degrees)

        component = BendProcedure.registered.bend(group, axes, bender)

        assert(BendProcedure.registered.generates?(component.definition))
      end

      def test_generates_no_definition_without_its_identifier
        definition = bend_as_component(create_solid(BendAxes::X))

        refute(BendProcedure.registered.generates?(definition))
      end

      def test_generates_no_definition_that_is_not_procedural
        definition = create_solid(BendAxes::X).definition

        refute(BendProcedure.registered.generates?(definition))
      end

      def test_generates_no_definition_with_another_procedure
        definition = create_follow_me_component.definition

        refute(BendProcedure.registered.generates?(definition))
      end

      def test_registered_is_one_procedure_that_sketchup_knows
        procedure = BendProcedure.registered

        assert_same(procedure, BendProcedure.registered)
        # SketchUp refuses to register a procedure a second time.
        refute(Sketchup.register_procedure(procedure))
      end

      def test_registered_reports_a_procedure_that_sketchup_refuses
        registered = BendProcedure.registered
        timers = []
        keep_timer = ->(_seconds, _repeat = false, &block) { timers << block }
        reported = []
        BendProcedure.instance_variable_set(:@registered, nil)

        ERROR_REPORTER.stub(:handle, ->(error) { reported << error.message }) {
          UI.stub(:start_timer, keep_timer) {
            Sketchup.stub(:register_procedure, false) { BendProcedure.registered }
          }
          assert_empty(reported, 'Reported while registering')
          timers.each(&:call)
        }

        assert_equal(["SketchUp did not register the procedure #{BendProcedure::ID}."], reported)
      ensure
        BendProcedure.instance_variable_set(:@registered, registered)
      end

      def test_bend_with_a_procedure_that_sketchup_refused_generates_the_bend
        group = create_solid(BendAxes::X)
        axes = BendAxes.along(group, BendAxes::X).first
        bender = Bender.new(group, axes.segment, axes.normal)
        bender.bend_by_angle(60.degrees)
        # SketchUp refuses this one, because the identifier is registered.
        refused = BendProcedure.new

        component = refused.bend(group, axes, bender)

        assert(component.definition.procedural?)
        assert_operator(positions(component.definition.entities).size, :>,
                        solid_corners(BendAxes::X).size)
      end

      def test_run_returns_an_error_and_reports_it_after_the_run
        definition = bend_as_component(create_solid(BendAxes::X))
        fail_to_bend = ->(*_arguments) { raise 'The bend failed.' }
        timers = []
        keep_timer = ->(_seconds, _repeat = false, &block) { timers << block }
        reported = []
        result = nil

        ERROR_REPORTER.stub(:handle, ->(error) { reported << error.message }) {
          UI.stub(:start_timer, keep_timer) {
            Bender.stub(:new, fail_to_bend) {
              result = BendProcedure.registered.run(
                  model:      Sketchup.active_model,
                  definition: definition,
                  parameters: definition.get_procedure_parameters
              )
            }
          }
          assert_empty(reported, 'Reported during the run')
          timers.each(&:call)
        }

        assert_equal([{ title: 'Unable to Bend', description: 'The bend failed.' }], result)
        assert_equal(['The bend failed.'], reported)
        assert_empty(definition.entities.to_a)
      end

    end # class
  end # module
end # module
