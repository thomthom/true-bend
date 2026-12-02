require 'tt_truebend/gl/axis_buttons'
require 'tt_truebend/gl/boundingbox'
require 'tt_truebend/helpers/instance'
require 'tt_truebend/manipulators/drag_handle'
require 'tt_truebend/observers/transaction'
require 'tt_truebend/tools/truebend_menu'
require 'tt_truebend/tools/truebend_options'
require 'tt_truebend/app_settings'
require 'tt_truebend/bend_axes'
require 'tt_truebend/bend_procedure'
require 'tt_truebend/bender'
require 'tt_truebend/validator'
require 'tt_truebend/vcb_parser'

module TT::Plugins::TrueBend
  class TrueBendTool

    include InstanceHelper
    include TrueBendMenu
    include TrueBendOptions

    # Raised when the pre-conditions for the tool to operate isn't met.
    class BendError < RuntimeError; end

    # The handle for the direction the instance is currently set up to bend in.
    ACTIVE_HANDLE_COLOR = 'red'.freeze
    # The handles for the other directions the instance can be bent in.
    INACTIVE_HANDLE_COLOR = [96, 96, 96].freeze

    # The arrow keys pick the axis to bend along, the same way they lock the
    # native tools to an axis.
    AXIS_KEYS = {
      VK_RIGHT => BendAxes::X,
      VK_LEFT  => BendAxes::Y,
      VK_UP    => BendAxes::Z,
    }.freeze
    AXIS_KEY_NAMES = ['Right Arrow', 'Left Arrow', 'Up Arrow'].freeze

    # The edges of the bounds that stand for the axis under the cursor.
    HOVER_EDGE_WIDTH = 4

    # The input mode determines how VCB input without a unit suffix is
    # interpreted.
    INPUT_MODES = [:angle, :distance, :radius, :sagitta].freeze

    # @param [Sketchup::ComponentInstance, Sketchup::Group] instance
    def initialize(instance)
      @instance = instance
      # The model the instance is in. It is not the active model when several
      # are open and the user is working in another.
      @model = instance.model
      @input_mode = stored_input_mode
      @boundingbox = BoundingBoxWidget.new(instance)
      @axis_buttons = AxisButtons.new
      @option_buttons = OptionButtons.new

      # The ways the instance can be bent, each with the handle to bend it by.
      # @return [Hash{BendAxes => DragHandle}]
      @handles = {}
      # The way the instance is currently set up to bend, and the handle for it.
      @axes = nil
      @manipulator = nil
      @bender = nil
      @cached_direction = nil
      # These track the hover and press state of the viewport controls.
      @hover_axis = nil
      @hover_option = nil
      @pressed_control = nil
      # Bend along the red axis unless the instance has no length along it.
      axes = [BendAxes::X, BendAxes::Y, BendAxes::Z]
      axis = axes.find { |candidate| can_bend_along?(candidate) }
      raise BendError, 'zero length distance to bend' if axis.nil?

      @axis_buttons.disabled = axes.reject { |candidate| can_bend_along?(candidate) }
      select_axis(axis)
      restore_bend if bent?(@instance)

      @observer = TransactionObserver.new(&method(:on_transaction))
    end

    def enableVCB?
      true
    end

    def activate
      attach_observers
      update_ui
      @model.active_view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Sketchup::View] view
    def deactivate(view)
      detach_observers
      view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Sketchup::View] view
    def suspend(view)
      update_ui
      view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Sketchup::View] view
    def resume(view)
      view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    def onReturn(_view)
      commit_bend
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Sketchup::View] view
    def onCancel(_reason, view)
      view = HighDpiView.new(view)
      reset_bend(view)
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Integer] key
    # @param [Integer] _repeat
    # @param [Integer] _flags
    # @param [Sketchup::View] view
    def onKeyDown(key, _repeat, _flags, view)
      axis = AXIS_KEYS[key]
      return false if axis.nil? || @manipulator.drag?

      choose_axis(axis)
      update_ui
      view.invalidate
      true
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [String] text
    # @param [Sketchup::View] view
    def onUserText(text, view)
      view = HighDpiView.new(view)
      input = VCBParser.new(text)
      if input.modifier? && input.segments?
        segments = input.segments.min(Bender::MIN_SUBDIVISIONS).max(Bender::MAX_SUBDIVISIONS)
        @bender.subdivisions = segments.value
        return
      end
      mode = input.modifier? ? typed_input_mode(input) : @input_mode
      # Parse before switching the mode, so that invalid input doesn't change it.
      value = typed_value(input, mode)
      self.input_mode = mode
      # Adjust the last value.
      unless @bender.can_bend?
        return UI.beep
      end

      bend_by(mode, value)
    rescue VCBParser::InputError, Validator::ValidationError => error
      # TODO: Don't emit error message directly to user.
      UI.messagebox(error.message)
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    ensure
      update_ui
      view.invalidate
    end

    # @param [Integer] flags
    # @param [Integer] x
    # @param [Integer] y
    # @param [Sketchup::View] view
    def onLButtonDown(flags, x, y, view)
      x, y = DPI.logical_pixels(x, y)
      view = HighDpiView.new(view)
      # The buttons are in front of everything else.
      @pressed_control = button_at(x, y)
      unless @pressed_control || press_handle(flags, x, y, view)
        @pressed_control = control_at(x, y, view)
      end
      view.invalidate
      update_ui
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Integer] flags
    # @param [Integer] x
    # @param [Integer] y
    # @param [Sketchup::View] view
    def onLButtonUp(flags, x, y, view)
      x, y = DPI.logical_pixels(x, y)
      view = HighDpiView.new(view)
      @handles.each_value { |handle| handle.onLButtonUp(flags, x, y, view) }
      # A click is the mouse button going down and up on the same control.
      pressed = @pressed_control
      @pressed_control = nil
      choose(pressed) if pressed && pressed == control_at(x, y, view)
      update_ui
      view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Integer] _flags
    # @param [Integer] x
    # @param [Integer] y
    # @param [Sketchup::View] view
    def onLButtonDoubleClick(_flags, x, y, view)
      x, y = DPI.logical_pixels(x, y)
      view = HighDpiView.new(view)
      # On a button or an edge the second click of a double click is a click
      # like the first, which the mouse button going up completes.
      @pressed_control = control_at(x, y, view)
      commit_bend if @pressed_control.nil?
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Integer] flags
    # @param [Integer] x
    # @param [Integer] y
    # @param [Sketchup::View] view
    def onMouseMove(flags, x, y, view)
      x, y = DPI.logical_pixels(x, y)
      view = HighDpiView.new(view)
      @handles.each_value { |handle| handle.onMouseMove(flags, x, y, view) }
      hover(@manipulator.picked? ? nil : control_at(x, y, view))
      view.tooltip = hover_hint || ''
      update_ui
      view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Sketchup::View] view
    def onMouseLeave(view)
      hover(nil)
      view.invalidate
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @return [Geom::BoundingBox]
    def getExtents
      bounds = Geom::BoundingBox.new
      bounds.add(@bender.bounds)
      view = @model.active_view
      @handles.each_value { |handle| bounds.add(handle.bounds(view)) }
      bounds
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    # @param [Sketchup::View] view
    def draw(view)
      view = HighDpiView.new(view)
      @bender.draw(view)
      @boundingbox.draw(view) if SETTINGS.debug_draw_boundingbox?
      @boundingbox.draw_axis(view, @hover_axis, HOVER_EDGE_WIDTH) if @hover_axis
      @handles.each_value { |handle| handle.draw(view) unless handle == @manipulator }
      @manipulator.draw(view)
      @bender.draw_faces(view)
      draw_axis_buttons(view)
      draw_option_buttons(view)
      # The bender puts the measures of the bend in the tooltip. What a click
      # where the cursor is would do goes before that.
      hint = hover_hint
      view.tooltip = hint if hint
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    private

    # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
    def can_bend_along?(axis)
      BendAxes.along(@instance, axis).all?(&:can_bend?)
    end

    # Offers the mouse button going down to the handles.
    #
    # @param [Integer] flags
    # @param [Integer] x
    # @param [Integer] y
    # @param [Sketchup::View] view
    # @return [DragHandle, nil] The handle that was picked.
    def press_handle(flags, x, y, view)
      # The active handle gets the first go, in case handles overlap on screen.
      handles = [@manipulator] + (@handles.values - [@manipulator])
      picked = handles.find { |handle|
        handle.onLButtonDown(flags, x, y, view)
        handle.picked?
      }
      select_bend(@handles.key(picked)) if picked && picked != @manipulator
      picked
    end

    # Bends along the given axis. Choosing the axis already in use switches to
    # the other direction the instance can be bent in along that axis.
    #
    # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
    def choose_axis(axis)
      if axis == @axes.axis
        select_bend((@handles.keys - [@axes]).first)
      elsif can_bend_along?(axis)
        select_axis(axis)
      else
        UI.beep
      end
    end

    # Handles a click on a control.
    #
    # @param [Array(Symbol, Object)] control See {#control_at}.
    def choose(control)
      kind, choice = control
      kind == :option ? choose_option(choice) : choose_axis(choice)
    end

    # @param [Array(Symbol, Object), nil] control The control under the
    #   cursor. See {#control_at}.
    def hover(control)
      kind, choice = control
      @hover_option = kind == :option ? choice : nil
      @hover_axis = kind && kind != :option ? choice : nil
    end

    # @return [String, nil] The tooltip for the hovered control.
    def hover_hint
      return option_hint(@hover_option) if @hover_option

      @hover_axis ? axis_hint(@hover_axis) : nil
    end

    # @param [Integer] x
    # @param [Integer] y
    # @return [Array(Symbol, Object), nil] `[:button, axis]` or
    #   `[:option, option]`.
    def button_at(x, y)
      axis = @axis_buttons.pick(x, y)
      return [:button, axis] if axis

      option = @option_buttons.pick(x, y)
      option ? [:option, option] : nil
    end

    # Buttons take priority over handles, and handles over bounding box edges.
    #
    # @param [Integer] x
    # @param [Integer] y
    # @param [Sketchup::View] view
    # @return [Array(Symbol, Object), nil] `[:button, axis]`,
    #   `[:option, option]` or `[:edges, axis]`.
    def control_at(x, y, view)
      button = button_at(x, y)
      return button if button
      return nil if @handles.each_value.any? { |handle| handle.at?(x, y, view) }

      axis = @boundingbox.pick_axis(x, y, view)
      axis ? [:edges, axis] : nil
    end

    # What choosing the given axis does.
    #
    # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
    # @return [String]
    def axis_hint(axis)
      name = AXIS_NAMES[axis].downcase
      if axis == @axes.axis
        "Switch the bend direction (#{AXIS_KEY_NAMES[axis]})"
      elsif can_bend_along?(axis)
        "Bend along the #{name} (#{AXIS_KEY_NAMES[axis]})"
      else
        "No length to bend along the #{name}"
      end
    end

    # @param [Sketchup::View] view
    def draw_axis_buttons(view)
      @axis_buttons.selected = @axes.axis
      @axis_buttons.hovered = @hover_axis
      @axis_buttons.draw(view)
    end

    # Sets which axis of the instance to bend it along. The bend is kept. An
    # instance that is already bent starts with the direction that is stored
    # for the axis.
    #
    # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
    def select_axis(axis)
      options = BendAxes.along(@instance, axis)
      @handles = options.each_with_object({}) { |axes, handles|
        handles[axes] = create_handle(axes)
      }
      face = stored_face(axis)
      select_bend(options.find { |axes| axes.face == face } || options.first)
    end

    # @param [Integer] axis `BendAxes::X`, `BendAxes::Y` or `BendAxes::Z`
    # @return [Array(Integer, Integer), nil] The face that is stored for a bend
    #   along the axis, when the instance is already bent.
    def stored_face(axis)
      bent?(@instance) ? BendProcedure.registered.face_along(@instance, axis) : nil
    end

    # Selects one of the available bend directions. The current bend is
    # preserved by angle, distance, radius or sagitta, depending on the input
    # mode.
    #
    # @param [BendAxes] axes One of the keys in `@handles`.
    def select_bend(axes)
      previous = @bender
      @bender = Bender.new(@instance, axes.segment, axes.normal)
      # The options of the previous bender are kept, because those of an
      # instance that is already bent can differ from the settings.
      @bender.segmented = previous ? previous.segmented : SETTINGS.bend_segmented?
      @bender.soft_smooth = previous ? previous.soft_smooth : SETTINGS.bend_soft_smooth?
      @cached_direction = nil

      @axes = axes
      @manipulator = @handles[axes]
      @handles.each_value { |handle| handle.color = INACTIVE_HANDLE_COLOR }
      @manipulator.color = ACTIVE_HANDLE_COLOR
      return if previous.nil?

      @bender.subdivisions = previous.subdivisions
      case @input_mode
      when :distance
        @bender.match_distance(previous)
      when :radius
        @bender.match_radius(previous)
      when :sagitta
        @bender.match_sagitta(previous)
      else
        @bender.match_angle(previous)
      end
    end

    # @param [BendAxes] axes
    # @return [DragHandle]
    def create_handle(axes)
      handle = DragHandle.new(axes.face_center, axes.normal)
      handle.on_drag { |direction|
        @cached_direction ||= @bender.direction
        @bender.bend(@cached_direction + direction)
      }
      handle.on_drag_complete {
        @cached_direction = nil
      }
      handle
    end

    def commit_bend
      return unless @bender.can_bend?
      return change_bend if bent?(@instance)

      @model.start_operation('Bend', true)
      bend_procedurally || @bender.commit
      @model.commit_operation
      @model.tools.pop_tool
    end

    # Sets the tool up with the bend of an instance that is already bent.
    def restore_bend
      procedure = BendProcedure.registered
      axis = procedure.axis_of(@instance)
      return unless can_bend_along?(axis)

      select_axis(axis)
      procedure.restore(@bender, @instance)
      @manipulator.distance = @bender.distance
    end

    # Changes the bend of an instance that is already bent. A bend of its
    # generated geometry would be lost the next time SketchUp generates it.
    def change_bend
      @model.start_operation('Bend', true)
      BendProcedure.registered.change_bend(@instance, @axes, @bender)
      @model.commit_operation
      @model.tools.pop_tool
    end

    # Bends the instance as a procedural component, in the SketchUp versions
    # that have them. The bend can then be changed after the tool is done.
    #
    # @return [Sketchup::ComponentInstance, nil] The bent instance, or `nil`
    #   when the tool has to bend the geometry itself.
    def bend_procedurally
      return nil unless defined?(BendProcedure)

      BendProcedure.registered.bend(@instance, @axes, @bender)
    end

    # @param [Sketchup::View] view
    def reset_bend(view)
      @bender.reset
      @handles.each_value(&:reset)
      # The instance is gone when the tool is cancelled by an undo that erased
      # it.
      restore_bend if @instance.valid? && bent?(@instance)
      update_ui
      view.invalidate
    end

    # @return [Symbol] The persisted input mode, or `:angle` if it is invalid.
    def stored_input_mode
      mode = SETTINGS.bend_input_mode
      INPUT_MODES.include?(mode) ? mode : :angle
    end

    # Sets the input mode and persists it.
    #
    # @param [Symbol] mode One of `INPUT_MODES`.
    def input_mode=(mode)
      @input_mode = mode
      # Another tool instance might have changed the persisted mode.
      return if SETTINGS.bend_input_mode == mode

      SETTINGS.bend_input_mode = mode
    end

    # @param [VCBParser] input Input with a unit suffix.
    # @return [Symbol] The input mode the suffix selects.
    def typed_input_mode(input)
      return :angle if input.degrees?
      return :radius if input.radius?
      return :sagitta if input.sagitta?

      # Any other suffix is assumed to be a length unit.
      :distance
    end

    # @param [VCBParser] input
    # @param [Symbol] mode One of `INPUT_MODES`.
    # @return [Numeric] Radians for `:angle`, otherwise a `Length`.
    #
    # @raise [VCBParser::InputError]
    def typed_value(input, mode)
      case mode
      when :distance then input.length.value
      when :radius then input.radius.value
      when :sagitta then input.sagitta.value
      else input.degrees.value
      end
    end

    # @param [Symbol] mode One of `INPUT_MODES`.
    # @param [Numeric] value See {#typed_value}.
    def bend_by(mode, value)
      case mode
      when :distance
        # NOTE: This length is relative to the segment length.
        #       Negative values flips the direction.
        #       Values larger than segment length is capped.
        @bender.distance = value
      when :radius
        return UI.beep if value.to_f == 0.0

        @bender.radius = value
      when :sagitta
        @bender.sagitta = value
      else
        @bender.angle = value
      end
      @manipulator.distance = @bender.distance
    end

    def update_ui
      if @manipulator.drag?
        Sketchup.status_text = 'Drag to adjust the amount of bend.'
      else
        Sketchup.status_text = 'Pick a handle to start bending the instance. ' \
                               'Click an axis button or an edge of the bounding box, ' \
                               'or use the arrow keys, to bend along another axis.'
      end
      case @input_mode
      when :distance
        Sketchup.vcb_label = 'Distance'
        Sketchup.vcb_value = @bender.distance
      when :radius
        Sketchup.vcb_label = 'Radius'
        # The radius is infinite when there is no bend.
        Sketchup.vcb_value = @bender.bending? ? @bender.radius : ''
      when :sagitta
        Sketchup.vcb_label = 'Sagitta'
        Sketchup.vcb_value = @bender.sagitta
      else
        Sketchup.vcb_label = 'Angle'
        Sketchup.vcb_value = Sketchup.format_angle(@bender.angle)
      end
    end

    # @param [Sketchup::Model] model
    def on_transaction(model, _type)
      model.select_tool(nil)
    rescue Exception => exception
      ERROR_REPORTER.handle(exception)
    end

    def attach_observers
      return unless @model.valid?

      @model.remove_observer(@observer)
      @model.add_observer(@observer)
    end

    # The model is no longer valid once it has been closed.
    def detach_observers
      return unless @model.valid?

      @model.remove_observer(@observer)
    end

  end # class
end # module
