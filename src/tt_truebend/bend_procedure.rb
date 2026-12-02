require 'json'

require 'tt_truebend/dpi/view'
require 'tt_truebend/helpers/instance'
require 'tt_truebend/observers/transaction'
require 'tt_truebend/tools/truebend_menu'
require 'tt_truebend/tools/truebend_options'
require 'tt_truebend/bend_axes'
require 'tt_truebend/bender'

module TT::Plugins::TrueBend
  # Procedural components were added in SketchUp 2027. Older versions load this
  # file as well, and define nothing.
  if defined?(Sketchup::Procedure)

    # Generates the geometry of a procedural component by bending the geometry
    # that the component was made from. The bend is made in the coordinates of
    # the component definition.
    class BendProcedure < Sketchup::Procedure

      include InstanceHelper

      # SketchUp stores the identifier in every model that uses the procedure.
      ID = 'thomthom.truebend.bend'.freeze
      VERSION = 1

      MIN_SEGMENTS = Bender::MIN_SUBDIVISIONS
      # SketchUp generates the bend as soon as a number is entered.
      MAX_SEGMENTS = Bender::MAX_SUBDIVISIONS

      # The axis the geometry is bent along, by the value of the `axis`
      # parameter.
      AXES = {
        'x' => BendAxes::X,
        'y' => BendAxes::Y,
        'z' => BendAxes::Z,
      }.freeze

      # The face of the bounds that a positive angle bends the geometry
      # towards, by the value of a face parameter.
      FACES = {
        'front' => BendAxes::FRONT,
        'right' => BendAxes::RIGHT,
        'top'   => BendAxes::TOP,
      }.freeze

      # The parameter that contains the face the geometry is bent towards, by
      # the value of the `axis` parameter. Each axis has a parameter of its
      # own, because each has its own two faces to choose from.
      FACE_PARAMETERS = { 'x' => :face_x, 'y' => :face_y, 'z' => :face_z }.freeze

      # The face that the geometry is bent towards along each axis, until
      # another one is chosen.
      DEFAULT_FACES = FACE_PARAMETERS.to_h { |axis, parameter|
        [parameter, FACES.key(BendAxes::FACES[AXES[axis]].first)]
      }.freeze

      ERROR_TITLE = 'Unable to Bend'.freeze

      # The name of the definition of a bent group that has no name.
      DEFINITION_NAME = 'Bend'.freeze

      # How much the scale of an instance can differ between its axes, as a
      # ratio, and still count as the same scale.
      SCALE_TOLERANCE = 1.0e-9

      # What is drawn while a bent component is open for editing. It is kept
      # from one redraw to the next, because slicing the source for every
      # redraw is slow.
      #
      # @!attribute control_entities
      #   @return [Sketchup::Entities] The source that is drawn bent.
      # @!attribute parameters
      #   @return [Hash{Symbol => Object}]
      # @!attribute bender
      #   @return [Bender, nil] `nil` when the parameters leave the source
      #     unbent.
      # @!attribute bounds
      #   @return [Geom::BoundingBox] The bounds of what the bender draws.
      Preview = Struct.new(:control_entities, :parameters, :bender, :bounds)

      # Registers the procedure with SketchUp the first time it is called.
      #
      # @return [BendProcedure]
      def self.registered
        @registered ||= new.tap { |procedure|
          report_unregistered unless Sketchup.register_procedure(procedure)
        }
      end

      # SketchUp refuses a procedure whose identifier is registered already,
      # which another copy of the extension can have done. The error is
      # reported from a timer, because SketchUp is loading its extensions when
      # the procedure is registered.
      def self.report_unregistered
        raise "SketchUp did not register the procedure #{ID}."
      rescue RuntimeError => error
        UI.start_timer(0, false) { ERROR_REPORTER.handle(error) }
      end
      private_class_method :report_unregistered

      def initialize
        # SketchUp shows the description when the procedure of a component is
        # not available.
        super(id: ID, description: EXTENSION[:name], version: VERSION)
      end

      # The identifier of the procedure is a parameter without a widget.
      #
      # @param [Hash] _args
      # @return [String] JSON
      def declare_params_and_ui(_args)
        widgets = {
          'angle' => {
            'widgetType' => 'text',
            'valueType'  => 'angle',
            'label'      => 'Angle',
          },
          'axis'  => {
            'widgetType' => 'select',
            'label'      => 'Bend Along',
            'options'    => AXES.map { |name, axis| [name, TrueBendMenu::AXIS_NAMES[axis]] },
          },
        }
        FACE_PARAMETERS.each { |axis, parameter|
          widgets[parameter.to_s] = face_widget(AXES[axis])
        }
        ::JSON.generate(widgets.merge(option_widgets))
      end

      # @param [Hash] args
      # @return [Hash{String => Hash}]
      def get_widget_states(args)
        parameters = args[:parameters]
        # A bend that is not segmented is always soft and smooth.
        states = { 'soft_smooth' => { enabled: parameters[:segmented] == true } }
        FACE_PARAMETERS.each { |axis, parameter|
          states[parameter.to_s] = { visible: parameters[:axis] == axis }
        }
        states
      end

      # @param [Hash] args
      # @return [true, Array<Hash>]
      def validate(args)
        errors = parameter_errors(args[:parameters])
        return true if errors.empty?

        errors.map { |description| { title: ERROR_TITLE, description: description } }
      end

      # @param [Hash] args
      # @return [true, Array<Hash>]
      def run(args)
        definition = args[:definition]
        parameters = args[:parameters]
        source = definition.control_entities
        output = definition.entities
        remove_output_definitions(definition, args[:model])
        output.clear!
        errors = validate(model: args[:model], control_entities: source, parameters: parameters)
        return errors unless errors == true

        # The bender bends an instance, so the source is bent as a group.
        group = output.add_group
        group.entities.add_copy(source.to_a)
        bend_group(group, parameters).explode
        true
      rescue Exception => exception
        output.clear! if output
        report_later(exception)
        [{ title: ERROR_TITLE, description: exception.message }]
      end

      # Draws the bend of the source while the component is open for editing.
      # SketchUp shows the source then, and not the output.
      #
      # @param [Hash] args
      # @return [nil]
      def draw(args)
        bender = preview(args).bender
        return nil if bender.nil?

        view = HighDpiView.new(args[:view])
        bender.draw_edges(view)
        bender.draw_faces(view)
        nil
      rescue Exception => exception
        # Nothing is drawn until the model changes, so that the error is not
        # reported for every redraw.
        @preview = unbent_preview(args)
        report_later(exception)
        nil
      end

      # @param [Hash] args
      # @return [Geom::BoundingBox] The bounds of what {#draw} draws.
      def get_extents(args)
        preview(args).bounds
      end

      # @param [Hash] args
      # @return [nil]
      def on_open_close(args)
        return nil unless args[:action] == :close

        @preview = nil
        args[:model].remove_observer(preview_observer)
        nil
      end

      # Bends an instance by attaching the procedure to its definition, which
      # bends every instance of that definition. A group is replaced by a
      # component instance, because the definition of a group cannot be
      # procedural. Call this within an operation.
      #
      # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
      # @param [BendAxes] axes The way the bender is set up to bend the
      #   instance.
      # @param [Bender] bender
      # @return [Sketchup::ComponentInstance, nil] The bent instance, or `nil`
      #   when the procedure cannot generate the bend of the bender. The model
      #   is not changed then.
      def bend(instance, axes, bender)
        return nil unless can_bend?(instance)

        parameters = DEFAULT_FACES.merge(parameters_for(axes, bender))
        source = definition(instance).entities
        # SketchUp rolls back the open operation when the parameters are
        # refused while the procedure is attached.
        errors = validate(model: instance.model, control_entities: source, parameters: parameters)
        return nil unless errors == true

        component = as_component(instance)
        # The procedure is attached by its identifier. SketchUp accepts a
        # procedure that it has refused to register, and then generates
        # nothing.
        component.definition.attach_procedure(ID, parameters)
        component
      end

      # SketchUp does not tell which procedure a definition has, so the
      # procedure stores its identifier as a parameter of every bend.
      #
      # @param [Sketchup::ComponentDefinition] definition
      # @return [Boolean] Whether the procedure generates the geometry of the
      #   definition.
      def generates?(definition)
        definition.procedural? && definition.get_procedure_parameters[:procedure] == ID
      end

      # @param [Sketchup::ComponentInstance] instance An instance that the
      #   procedure has bent.
      # @return [Integer] The axis that the instance is bent along, which is
      #   `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`.
      def axis_of(instance)
        AXES[definition(instance).get_procedure_parameters[:axis]]
      end

      # @param [Sketchup::ComponentInstance] instance An instance that the
      #   procedure has bent.
      # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
      # @return [Array(Integer, Integer)] The face that is chosen for a bend
      #   along the axis, which need not be the axis the instance is bent along.
      def face_along(instance, axis)
        face_of(definition(instance).get_procedure_parameters, AXES.key(axis))
      end

      # Sets a bender up with the bend of an instance that the procedure has
      # bent.
      #
      # @param [Bender] bender A bender that bends the instance along the axis
      #   that {#axis_of} returns, towards the face that {#face_along} returns
      #   for that axis.
      # @param [Sketchup::ComponentInstance] instance
      def restore(bender, instance)
        apply(definition(instance).get_procedure_parameters, bender)
      end

      # Changes the bend of an instance that the procedure has bent, which
      # changes every instance of its definition. Call this within an
      # operation.
      #
      # @param [Sketchup::ComponentInstance] instance
      # @param [BendAxes] axes The way the bender is set up to bend the
      #   instance.
      # @param [Bender] bender
      def change_bend(instance, axes, bender)
        definition = definition(instance)
        # The faces that are chosen for the other axes are kept.
        parameters = definition.get_procedure_parameters.merge(parameters_for(axes, bender))
        definition.set_procedure_parameters(parameters)
      end

      private

      # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
      def can_bend?(instance)
        # SketchUp refuses a second procedure on a definition.
        return false if definition(instance).procedural?

        keeps_shape?(instance.transformation)
      end

      # The bender bends in the coordinates of the model, and the procedure in
      # the coordinates of the definition. The two bends only have the same
      # shape when the instance is scaled equally along its axes and is not
      # skewed.
      #
      # @param [Geom::Transformation] transformation
      def keeps_shape?(transformation)
        axes = BendAxes::AXES.map { |axis| axis.transform(transformation) }
        scale = axes.first.length.to_f
        return false unless axes.all? { |axis|
          (axis.length.to_f - scale).abs <= scale * SCALE_TOLERANCE
        }

        axes.combination(2).all? { |axis, other| axis.perpendicular?(other) }
      end

      # @param [BendAxes] axes
      # @param [Bender] bender
      # @return [Hash{Symbol => Object}]
      def parameters_for(axes, bender)
        axis = AXES.key(axes.axis)
        {
          procedure: ID,
          angle: bender.concave? ? bender.angle : -bender.angle,
          axis: axis,
          FACE_PARAMETERS[axis] => FACES.key(axes.face),
          segments: bender.subdivisions,
          segmented: bender.segmented,
          soft_smooth: bender.soft_smooth,
        }
      end

      # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
      # @return [Sketchup::ComponentInstance]
      def as_component(instance)
        return instance unless instance.is_a?(Sketchup::Group)

        selection = instance.model.selection
        selected = selection.include?(instance)
        name = instance.name
        # SketchUp gives the component the tag, the material and the
        # attributes of the group, but not its name or its place in the
        # selection.
        component = instance.to_component
        component.name = name
        # The definition of a group has a generated name, such as "Group1".
        component.definition.name = name.empty? ? DEFINITION_NAME : name
        selection.add(component) if selected
        component
      end

      # @param [Sketchup::Group] group A copy of the source.
      # @param [Hash{Symbol => Object}] parameters
      # @return [Sketchup::Group] The group, bent by the parameters.
      def bend_group(group, parameters)
        # An axis that the geometry has no length along is not refused. Entity
        # Info would keep showing the refused axis, and SketchUp would then
        # refuse every later change as well. The geometry is left unbent.
        return group unless length_along?(group.entities.bounds, AXES[parameters[:axis]])

        bender = create_bender(group, parameters)
        return group unless bender.can_bend?

        group = bender.commit
        make_non_procedural(definition(group).entities)
        group
      end

      # Makes the procedural components in bent geometry non-procedural, with
      # the geometry that the bend left them. SketchUp discards the bend of a
      # procedural component when it generates the geometry of that component
      # again.
      #
      # Bending has made every nested instance unique, so the components in the
      # source keep their procedures.
      #
      # @param [Sketchup::Entities] entities
      def make_non_procedural(entities)
        entities.each { |entity|
          next unless instance?(entity)

          nested = definition(entity)
          nested.make_non_procedural(:keep_output) if nested.procedural?
          make_non_procedural(nested.entities)
        }
      end

      # Bending makes the nested instances unique, which adds definitions to
      # the model each time the output is generated. SketchUp removes a group
      # definition that has no instances left, but not a component definition.
      #
      # @param [Sketchup::ComponentDefinition] definition
      # @param [Sketchup::Model] model
      def remove_output_definitions(definition, model)
        output_definitions(definition).each { |nested|
          model.definitions.remove(nested) if nested.valid? && !nested.group?
        }
      end

      # @param [Sketchup::ComponentDefinition] definition
      # @return [Array<Sketchup::ComponentDefinition>] The definitions, of
      #   groups and of components, that nothing but the output uses.
      def output_definitions(definition)
        output_instances = definition.entities.select { |entity| instance?(entity) }
        candidates = definitions_in(definition.entities)
        exclusive = []
        # A definition is only used by the output if each of its instances is
        # in the output, or in a definition that is only used by the output.
        loop {
          found = (candidates - exclusive).select { |candidate|
            candidate.instances.all? { |instance|
              output_instances.include?(instance) || exclusive.include?(instance.parent)
            }
          }
          break if found.empty?

          exclusive.concat(found)
        }
        exclusive
      end

      # @param [Sketchup::Entities] entities
      # @param [Array<Sketchup::ComponentDefinition>] found
      # @return [Array<Sketchup::ComponentDefinition>] The definitions of the
      #   instances in the entities, and of the instances nested in those.
      def definitions_in(entities, found = [])
        entities.each { |entity|
          next unless instance?(entity)
          next if found.include?(entity.definition)

          found << entity.definition
          definitions_in(entity.definition.entities, found)
        }
        found
      end

      # @param [Hash] args The arguments of {#draw} or {#get_extents}.
      # @return [Preview]
      def preview(args)
        # The arguments don't tell which instance is open for editing. Nothing
        # is kept for a component that is closed, because it has the same
        # arguments once it is open.
        return unbent_preview(args) unless args[:model].active_entities == args[:control_entities]

        kept = @preview
        return kept if kept && kept.control_entities == args[:control_entities] &&
                       kept.parameters == args[:parameters]

        @preview = create_preview(args)
      end

      # @param [Hash] args The arguments of {#draw} or {#get_extents} for the
      #   component that is open for editing.
      # @return [Preview]
      def create_preview(args)
        model = args[:model]
        # The preview is discarded when the source changes, and no geometry
        # changes without a transaction.
        model.remove_observer(preview_observer)
        model.add_observer(preview_observer)
        bender = preview_bender(model.active_path.last, args[:parameters])
        return unbent_preview(args) if bender.nil?

        Preview.new(args[:control_entities], args[:parameters], bender, bender.bounds)
      rescue Exception => exception
        report_later(exception)
        unbent_preview(args)
      end

      # @param [Hash] args The arguments of {#draw} or {#get_extents}.
      # @return [Preview] A preview that draws nothing.
      def unbent_preview(args)
        Preview.new(args[:control_entities], args[:parameters], nil, Geom::BoundingBox.new)
      end

      # @param [Sketchup::ComponentInstance] instance The instance that is open
      #   for editing.
      # @param [Hash{Symbol => Object}] parameters
      # @return [Bender, nil] `nil` when the parameters leave the source
      #   unbent.
      def preview_bender(instance, parameters)
        return nil unless parameter_errors(parameters).empty?
        return nil unless length_along?(source_bounds(instance), AXES[parameters[:axis]])

        bender = create_bender(instance, parameters)
        bender.can_bend? ? bender : nil
      end

      # @return [TransactionObserver] Discards the preview when the model
      #   changes.
      def preview_observer
        @preview_observer ||= TransactionObserver.new { |_model, _type| @preview = nil }
      end

      # SketchUp is in the middle of an operation while it runs the procedure,
      # and the error dialog is modal on macOS, so the dialog is opened once
      # the procedure has returned.
      #
      # @param [Exception] exception
      def report_later(exception)
        UI.start_timer(0, false) { ERROR_REPORTER.handle(exception) }
      end

      # @param [Hash{Symbol => Object}] parameters
      # @return [Array<String>] What is wrong with the parameters.
      def parameter_errors(parameters)
        errors = [
          angle_error(parameters[:angle]),
          axis_error(parameters[:axis]),
          *face_errors(parameters),
          segments_error(parameters[:segments]),
        ]
        [:segmented, :soft_smooth].each { |name|
          next if [true, false].include?(parameters[name])

          errors << "The #{name} parameter must be true or false."
        }
        errors.compact
      end

      # @param [Object] angle
      # @return [String, nil]
      def angle_error(angle)
        return nil if angle.is_a?(Numeric) && angle.to_f.finite?

        'The angle must be a number.'
      end

      # @param [Object] segments
      # @return [String, nil]
      def segments_error(segments)
        return nil if segments.is_a?(Integer) && segments.between?(MIN_SEGMENTS, MAX_SEGMENTS)

        "The number of segments must be a whole number from #{MIN_SEGMENTS} to #{MAX_SEGMENTS}."
      end

      # @param [Object] axis
      # @return [String, nil]
      def axis_error(axis)
        return nil if AXES.key?(axis)

        "The axis must be one of #{AXES.keys.join(', ')}."
      end

      # @param [Hash{Symbol => Object}] parameters
      # @return [Array<String>]
      def face_errors(parameters)
        errors = FACE_PARAMETERS.map { |axis, parameter|
          faces = face_names(AXES[axis])
          next if faces.include?(parameters[parameter])

          "The #{parameter} parameter must be one of #{faces.join(', ')}."
        }
        errors.compact
      end

      # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
      # @return [Array<String>] The values of the face parameter of the axis.
      def face_names(axis)
        BendAxes::FACES[axis].map { |face| FACES.key(face) }
      end

      # @param [Hash{Symbol => Object}] parameters
      # @param [String] axis A key of `AXES`.
      # @return [Array(Integer, Integer)] The face that is chosen for a bend
      #   along the axis. The geometry is bent towards the one that is chosen
      #   for the axis it is bent along.
      def face_of(parameters, axis = parameters[:axis])
        FACES[parameters[FACE_PARAMETERS[axis]]]
      end

      # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
      # @return [Hash] The widget for the face that the geometry is bent
      #   towards along the axis.
      def face_widget(axis)
        {
          'widgetType' => 'select',
          'label'      => 'Towards',
          'options'    => face_names(axis).map { |name| [name, name.capitalize] },
        }
      end

      # @return [Hash{String => Hash}]
      def option_widgets
        hints = TrueBendOptions::OPTION_HINTS
        {
          'segments'    => {
            'widgetType' => 'text',
            'valueType'  => 'int',
            'label'      => 'Segments',
            'minValue'   => MIN_SEGMENTS,
            'maxValue'   => MAX_SEGMENTS,
          },
          'segmented'   => {
            'widgetType'  => 'checkbox',
            'label'       => 'Segmented',
            'description' => hints[:segmented],
          },
          'soft_smooth' => {
            'widgetType'  => 'checkbox',
            'label'       => 'Soften/Smooth',
            'description' => hints[:soft_smooth],
          },
        }
      end

      # @param [Geom::BoundingBox] bounds The bounds of the source.
      # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
      def length_along?(bounds, axis)
        return false if bounds.empty?

        extent = Geom::Vector3d.new(0, 0, 0)
        extent[axis] = bounds.max[axis] - bounds.min[axis]
        extent.valid?
      end

      # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
      # @param [Hash{Symbol => Object}] parameters
      # @return [Bender]
      def create_bender(instance, parameters)
        axes = BendAxes.new(instance, AXES[parameters[:axis]], face_of(parameters))
        bender = Bender.new(instance, axes.segment, axes.normal)
        apply(parameters, bender)
        bender
      end

      # @param [Hash{Symbol => Object}] parameters
      # @param [Bender] bender
      def apply(parameters, bender)
        bender.subdivisions = parameters[:segments]
        bender.segmented = parameters[:segmented]
        bender.soft_smooth = parameters[:soft_smooth]
        # An angle beyond a full circle is not refused, for the same reason as
        # an axis without length. It is clamped here, because the bender
        # computes a distance from the angle, which overflows for a very large
        # angle.
        bender.bend_by_angle(parameters[:angle].clamp(-Bender::TAU, Bender::TAU))
      end

    end # class

  end
end # module
