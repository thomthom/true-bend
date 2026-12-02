#-------------------------------------------------------------------------------
#
# Thomas Thomassen
# thomas[at]thomthom[dot]net
#
#-------------------------------------------------------------------------------

module TT::Plugins::TrueBend
  module Tests
    # Stands in for the view when something is asked to draw outside of a
    # redraw. It measures like the view it wraps, draws nothing, and keeps
    # the tooltip it is given.
    class ViewSpy

      DRAWING = %i[
        draw draw2d draw_points draw_text draw_line draw_lines draw_polyline
        drawing_color= line_width= line_stipple= set_color_from_line
      ].freeze

      attr_accessor :tooltip

      def initialize(view)
        @view = view
        @tooltip = ''
      end

      # The extension only takes a view.
      def is_a?(klass)
        klass == Sketchup::View || super
      end

      DRAWING.each { |name|
        define_method(name) { |*_arguments| nil }
      }

      def method_missing(name, *arguments, &block)
        return super unless @view.respond_to?(name)

        @view.public_send(name, *arguments, &block)
      end

      def respond_to_missing?(name, include_private = false)
        @view.respond_to?(name, include_private) || super
      end

    end

    # A `ViewSpy` that keeps what it is asked to draw.
    class RecordingViewSpy < ViewSpy

      # @return [Array<Array(Symbol, Array, Hash)>] The name, the arguments
      #   and the keyword arguments of each call.
      attr_reader :calls

      def initialize(view)
        super
        @calls = []
      end

      %i[draw draw2d draw_points drawing_color= line_stipple=].each { |name|
        define_method(name) { |*arguments, **options|
          @calls << [name, arguments, options]
          nil
        }
      }

    end

  end # module
end # module
