# TrueBend

SketchUp extension allowing you to bend instances to a given degree or radius, preserving the original length.

## Example Usage

![](docs/TrueBendDemo01.gif)

The length of the reference segment is preserved as the instance is bent:

![](docs/TrueBendPreserveLength.gif)

Use the VCB to enter an accurate bend angle:

![](docs/TrueBendVCBAngle.gif)

Use the VCB to adjust the segmentation by appending "s":

![](docs/TrueBendSegments.gif)

Toggle soft+smooth for the newly created edges:

![](docs/TrueBendSegmentedOption.gif)

## VCB Input

By default the VCB accepts the bend angle. Use the buttons in the viewport to switch input mode, or append a unit type:

* Angle Input: `45deg`
* Bend Distance: `500mm` (This should be a value less than the width of the bottom from bounding box segment.)
* Bend Radius: `400r` or `400mmr`
* Bend Sagitta: `50sg` or `50mmsg` (The height of the arc above its chord.)
* Segment Count: `8s`

## Procedural

In SketchUp 2027 or later the bent instance becomes a procedural component. To change the bend, select it and use Entity Info or TrueBend again. Edit the component to change the geometry.

## Bend Axis

By default the instance bends along its red axis. To bend along another axis:

* Click an axis button in the viewport.
* Click an edge of the bounding box along that axis.
* Press an arrow key: Right for red, Left for green and Up for blue.
* Pick the axis from Bend Along in the context menu.
