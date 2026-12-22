# Layout of Sabina.dmg for dmgbuild: dmgbuild -s dmg/settings.py Sabina build/Sabina.dmg
format = 'UDZO'
files = ['build/Sabina.app']
symlinks = {'Applications': '/Applications'}
icon = 'AppIcon.icns'
background = 'dmg/background.tiff'
window_rect = ((240, 180), (620, 428))
default_view = 'icon-view'
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 118
text_size = 13
icon_locations = {'Sabina.app': (165, 200), 'Applications': (455, 200)}
