"""Dibuja el ícono de la app."""
import cairocffi as c, math
S = 1024
surface = c.ImageSurface(c.FORMAT_RGB24, S, S)
x = c.Context(surface)
g = c.LinearGradient(0, 0, 0, S)
g.add_color_stop_rgb(0, .11, .15, .21); g.add_color_stop_rgb(1, .04, .055, .085)
x.set_source(g); x.paint()
x.set_source_rgb(.19, .24, .31); x.arc(512, 512, 330, 0, 2 * math.pi); x.fill()
x.set_source_rgb(.36, .80, .70); x.arc(512, 512, 128, 0, 2 * math.pi); x.fill()
x.set_source_rgb(1, 1, 1); x.set_line_width(38)
x.set_line_cap(c.LINE_CAP_ROUND); x.set_line_join(c.LINE_JOIN_ROUND)
for i in range(4):
    x.save(); x.translate(512, 512); x.rotate(i * math.pi / 2)
    x.move_to(-46, -212); x.line_to(0, -258); x.line_to(46, -212); x.stroke(); x.restore()
surface.write_to_png("App/Assets.xcassets/AppIcon.appiconset/icon.png")
