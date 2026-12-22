# Layout of Aitore.dmg for dmgbuild: dmgbuild -s dmg/settings.py Aitore build/Aitore.dmg
format = 'UDZO'
files = ['build/Aitore.app']
symlinks = {'Applications': '/Applications'}
icon = 'AppIcon.icns'
background = 'dmg/background.tiff'
window_rect = ((240, 180), (620, 428))
default_view = 'icon-view'
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
icon_size = 118
text_size = 13
icon_locations = {'Aitore.app': (165, 200), 'Applications': (455, 200)}
