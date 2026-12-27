fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'ta-arcade'
description 'Arcade games for the town. Slot "NEON SEVENS", pachinko "NOVA DROP", a coin pusher and a physics claw machine "NEON CLAW", all played on the machines in the world, with custom props, admin console and cash betting'
author 'Tani'
version '4.1.0'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/hud.css',
    'html/hud.js',
    'html/slot.js',
    'html/pachi.css',
    'html/pachi.js',
    'html/pachi_times.js',
    'html/pachi_lcd.html',
    'html/pachi_lcd.js',
    'html/pusher.css',
    'html/pusher.js',
    'html/crane.css',
    'html/crane.js',
    'html/admin.css',
    'html/admin.js',
    'html/img/*.png',
    'stream/ta_slot.ytyp',
    'stream/ta_pachi.ytyp',
    'stream/ta_pusher.ytyp',
    'stream/ta_crane.ytyp',
}

data_file 'DLC_ITYP_REQUEST' 'stream/ta_slot.ytyp'
data_file 'DLC_ITYP_REQUEST' 'stream/ta_pachi.ytyp'
data_file 'DLC_ITYP_REQUEST' 'stream/ta_pusher.ytyp'
data_file 'DLC_ITYP_REQUEST' 'stream/ta_crane.ytyp'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'shared/slot_engine.lua',
    'shared/pachi_board.lua',
    'shared/pusher_field.lua',
    'shared/crane_physics.lua',
    'shared/crane_piles.lua',
}

client_scripts {
    'client/main.lua',
    'client/stage.lua',
    'client/slot.lua',
    'client/pachi.lua',
    'client/pusher.lua',
    'client/crane.lua',
}

-- start.lua はゲームを登録した後に読む
server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
    'server/watch.lua',
    'server/slot.lua',
    'server/pachi_physics.lua',
    'server/pachi_engine.lua',
    'server/pachi.lua',
    'server/pusher_start.lua',
    'server/pusher_lottery.lua',
    'server/pusher.lua',
    'server/crane.lua',
    'server/start.lua',
}

dependencies {
    'ox_lib',
    'ox_target',
    'oxmysql',
    'qbx_core',
}
