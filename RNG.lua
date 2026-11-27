----------------------------------------------------------------------------------------
-- 狩人用 GearSwap スクリプト: ホバーショットの移動判定・高価な矢弾の外し忘れ防止・DistancePlus の自動切り替え
----------------------------------------------------------------------------------------

function get_sets()
    mote_include_version = 2
    include('Mote-Include.lua')
    set_language('japanese')
end

local res = require('resources')

-- ホバーショットの位置の記録用 (hovershot アドオンと同じ基準で判定する)
local last_shot_pos = nil       -- 前回、実際に撃ち終わった位置 {x, y}。nil なら次の1発目は判定しない
local last_shot_target = nil    -- 前回撃った敵の id (敵が変わったら層はリセット)

local function reset_hover_shot()
    last_shot_pos = nil
    last_shot_target = nil
end

-- 判定対象: 遠隔攻撃と、射撃(25)・弓術(26)の WS (近接 WS は対象外)
local function is_hover_shot_action(spell)
    if spell.action_type == 'Ranged Attack' then return true end
    if spell.type == 'WeaponSkill' then
        local ws = res.weapon_skills[spell.id]
        return ws ~= nil and (ws.skill == 25 or ws.skill == 26)
    end
    return false
end

local function has_hover_shot_buff()
    return buffactive['ホバーショット'] or buffactive['Hover Shot'] or buffactive[628]
end

function job_setup()
    state.Buff['ダブルショット'] = buffactive['ダブルショット'] or false
    state.IdleMode:options('Normal')
    state.OffenseMode:options('Normal','SubtleBlow','ACC')
    state.WeaponskillMode:options('Normal', 'SubtleBlow')
    state.RangedMode:options('Normal','Double','ACC')
    
    -- 武器の切り替え用の状態 (`gs c cycle MainWeapons` など。実際に持ち替える処理は user-globals.lua 側)
    state.MainWeapons  = M{'ネイグリング','ペルーン','マレヴォレンス','クラーケンクラブ'}
    state.SubWeapons   = M{'クラーケンクラブ','ヌスクシールド','クスタウィ+1'}
    state.RangeWeapons = M{'アナイアレイター','フォーマルハウト','ガーンデーヴァ','アルマゲドン','スパロウホーク'}
end

-- 遠隔攻撃のたびに全アイテム (数万件) を端から調べないよう、見つけた結果は名前ごとに覚える
-- (見つからなかった名前も覚える。装備を替えたときは別の名前になるだけなので、古い結果が間違うことはない)
local item_id_cache = {}
function get_item_id_by_name(name)
    if name == nil then return nil end
    local cached = item_id_cache[name]
    if cached ~= nil then return cached or nil end
    for id, item in pairs(res.items) do
        if item and (item.name == name or item.ja == name or item.en == name) then
            item_id_cache[name] = id
            return id
        end
    end
    item_id_cache[name] = false
    return nil
end

-- 遠隔武器の種別 (res の range_type: 'Gun' / 'Bow' / 'Crossbow')。名前が res に無ければ nil。
-- 矢弾の選択と DistancePlus の切り替えは、どちらもこの関数で武器の種別を決める
local function range_type_of(item_name)
    local item_id = get_item_id_by_name(item_name)
    local item = item_id and res.items[item_id]
    return item and item.range_type or nil
end

-- 武器の種別ごとの、物理の矢弾 (gear の名前) と、その種別に使える矢弾の種類 (res の ammo_type)
local PHYSICS_AMMO_KEY = {Gun = 'GunPhysics', Bow = 'BowPhysics', Crossbow = 'CrossbowPhysics'}
local AMMO_TYPE_FOR = {Gun = 'Bullet', Bow = 'Arrow', Crossbow = 'Bolt'}
local HAUKSBOK_AMMO = {['ホクスボクアロー'] = true, ['ホクスボクブレット'] = true}

-- 今の矢弾が、この種別の遠隔武器で撃てるか (ホクスボクの矢弾は遠隔攻撃・遠隔 WS には使わない)
local function ammo_fits(r_type, ammo_name)
    if not ammo_name or ammo_name == 'empty' or HAUKSBOK_AMMO[ammo_name] then return false end
    local item_id = get_item_id_by_name(ammo_name)
    local item = item_id and res.items[item_id]
    return item ~= nil and item.ammo_type ~= nil and item.ammo_type == AMMO_TYPE_FOR[r_type]
end

-------------------------------------------------------------------
-- 遠隔攻撃の矢弾の自動選択 (銃・弓・クロスボウ)
-------------------------------------------------------------------
function job_post_pretarget(spell, action, spellMap, eventArgs)
    if not spell then return end
    local ammo_chosen = false
    local equipped_ammo = player and player.equipment and player.equipment.ammo
    local equipped_range = player and player.equipment and player.equipment.range

    -- 通常射撃と遠隔 WS (射撃・弓術): 発動の前に、装備中の遠隔武器に合う矢弾を選ぶ。
    --   通常射撃はいつも物理の矢弾にする。遠隔 WS は、今の矢弾が武器に合わない (外れている・ホクスボク・種類違い) ときだけ
    --   物理の矢弾にする (近接 WS の後処理が矢弾を外したあとでも撃てるように)
    if is_hover_shot_action(spell) then
        local r_type = gear and range_type_of(equipped_range)
        local key = r_type and PHYSICS_AMMO_KEY[r_type]
        local physics = key and gear[key]
        if physics and (spell.action_type == 'Ranged Attack' or not ammo_fits(r_type, equipped_ammo)) then
            equip({ammo = physics.name})
            ammo_chosen = true
        end
    elseif spell.name == 'サベッジブレード' and gear and gear['ホクスボクアロー'] then
        equip({ammo=gear['ホクスボクアロー'].name})
        ammo_chosen = true
    elseif spell.name == 'イオリアンエッジ' and gear and gear['ホクスボクブレット'] then
        equip({ammo=gear['ホクスボクブレット'].name})
        ammo_chosen = true
    end

    -- 高価なホクスボクアロー/ブレットの通常射撃・遠隔 WS での暴発を防ぐ
    -- (上で矢弾を選んだときは送らない。遅れて届く「外す」命令で、選んだ矢弾まで外さないため)
    if not ammo_chosen and equipped_ammo and HAUKSBOK_AMMO[equipped_ammo] then
        send_command('input /equip ammo')
    end
end

-------------------------------------------------------------------
-- ホバーショット: 前回の位置から 1 Ym 以上動いたかを、撃つ直前に確かめる
-------------------------------------------------------------------
function job_precast(spell, action, spellMap, eventArgs)
    if not spell then return end

    -- 遠隔攻撃 (RA) または射撃・弓術 WS を撃つ直前の判定 (近接 WS は対象外)
    if is_hover_shot_action(spell) then
        -- 射撃の開始時に、まだホクスボクの矢弾を着ている (物理の矢弾を選べなかった) なら撃たない
        if player and player.equipment and HAUKSBOK_AMMO[player.equipment.ammo] then
            eventArgs.cancel = true
            cancel_spell()
            add_to_chat(123, '[RNG.lua] ホクスボクの矢弾を装備しているため、射撃を止めました (物理の矢弾が見つかりません)')
            return
        end

        -- 自分の今の座標を取得
        local p_mob = windower.ffxi.get_mob_by_target('me')

        -- ホバーショットのバフがあるときだけ判定する
        -- 前回の射撃位置が無い (ホバーショット直後・敵が変わった) ときは 1 発目なので判定しない
        local same_target = spell.target and spell.target.id == last_shot_target
        if p_mob and has_hover_shot_buff() and last_shot_pos and same_target then
            -- 前回の射撃位置からの直線距離 (Ym) を計算
            local dist = math.sqrt((p_mob.x - last_shot_pos.x)^2 + (p_mob.y - last_shot_pos.y)^2)

            if dist >= 1.0 then
                add_to_chat(6, '[Hover OK] 移動距離: ' .. string.format("%.2f", dist) .. ' Ym (スタックを維持して射撃)')
            else
                add_to_chat(123, '[Hover NG] 移動距離: ' .. string.format("%.2f", dist) .. ' Ym (1 Ym 未満のため射撃をキャンセルしました)')
                
                -- 1 Ym 動けていないときは、遠隔攻撃をキャンセルして層を守る
                eventArgs.cancel = true
                return
            end
        end
        -- 位置の記録は、実際に撃ち終わったとき (job_post_aftercast) に行う
    end
end

function job_post_midcast(spell, action, spellMap, eventArgs)
    if spell.action_type == 'Ranged Attack' then
        -- ダブルショットのバフがあるときは、専用の装備 (sets.buff) に替える
        if buffactive['ダブルショット'] or buffactive['Double Shot'] then
            if sets.buff and sets.buff['ダブルショット'] then
                equip(sets.buff['ダブルショット'])
            end
        end
    elseif spell.name == 'トゥルーフライト' or spell.name == 'イオリアンエッジ' then
        if get_hachirin then
            equip(get_hachirin(spell.element))
        end
    end
end

function job_post_aftercast(spell, action, spellMap, eventArgs)
    -- ホバーショット: 撃ち終わった位置と敵を、次回の比較用に記録する (中断・射程外などで撃てなかったときは記録しない)
    if spell.english == 'Hover Shot' then
        reset_hover_shot()                  -- 使い直すと層はリセット
    elseif is_hover_shot_action(spell) and not spell.interrupted then
        local p_mob = windower.ffxi.get_mob_by_target('me')
        if p_mob then
            last_shot_pos = {x = p_mob.x, y = p_mob.y}
            last_shot_target = spell.target and spell.target.id
        end
    end

    -- 近接 WS のあとやホクスボク矢弾が残っている場合は外す
    local equipped_ammo = player and player.equipment and player.equipment.ammo
    if spell.name == 'サベッジブレード' or spell.name == 'イオリアンエッジ' or (equipped_ammo and HAUKSBOK_AMMO[equipped_ammo]) then
        send_command('input /equip ammo')
    end
end

-- ホバーショットのバフが付いた・切れたときは層をリセット (hovershot アドオンと同じ)
function job_buff_change(buff, gain, eventArgs)
    if buff == 'ホバーショット' or buff == 'Hover Shot' then
        reset_hover_shot()
    end
end

-- エリアを移動したら層をリセット (GearSwap がジョブファイルの読み直し時に自動で解除する)
windower.register_event('zone change', function()
    reset_hover_shot()
end)

-------------------------------------------------------------------
-- 装備している遠隔武器・遠隔武器の切り替えに合わせた DistancePlus の自動切り替え (DistancePlus が必要)
-------------------------------------------------------------------
-- `gs c cycle RangeWeapons` で遠隔武器が変わった瞬間に、
-- DistancePlus の `//dp gun` / `//dp bow` / `//dp xbow` を送る。
-- DistancePlus はコマンドを受けるたびにチャットへ 5 行出す。装備・状態の更新のたびに送るとチャットが流れるので、
-- 直前に送った種別を覚えておき、変わったときだけ送る (GearSwap を読み込み直すと、また 1 回送る)
local last_dp_mode = nil
local function set_distanceplus(mode)
    if mode == last_dp_mode then return end
    last_dp_mode = mode
    windower.send_command('dp ' .. mode)
end

local DP_MODE = {Gun = 'gun', Bow = 'bow', Crossbow = 'xbow'}

local function update_distanceplus(item_name)
    local mode = DP_MODE[range_type_of(item_name) or '']
    if mode then set_distanceplus(mode) end
end

function job_state_change(stateField, newValue, oldValue)
    -- 遠隔武器 (RangeWeapons) の選択が変わったとき
    if stateField == 'Range Weapons' or stateField == 'RangeWeapons' then
        local entry = gear and gear[newValue]
        update_distanceplus(type(entry) == 'table' and entry.name or newValue)
    end

    -- user-globals.lua に user_state_change があれば、それも呼ぶ
    if user_state_change then
        user_state_change(stateField, newValue, oldValue)
    end
end

-- 装備・状態が更新されたときにも、装備中の遠隔武器から確かめる (スパロウホークはサベッジブレード用なので対象外)
function job_update(cmdParams, eventArgs)
    if not player or not player.equipment then return end
    local ranged_weapon = player.equipment.range
    if ranged_weapon and not ranged_weapon:find('スパロウホーク', 1, true) and ranged_weapon ~= 'Sparrowhawk' then
        update_distanceplus(ranged_weapon)
    end
end
