"""Exercise the ordinary mod lifecycle in two isolated Lua 5.2 VMs."""
import json
import sys
import unittest
import uuid
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PROJECT / "out" / "lua-python"))
from lupa.lua52 import LuaRuntime, lua_type


def plain(value):
    if lua_type(value) != "table":
        return value
    return {k: plain(v) for k, v in value.items()}


def json_value(value):
    if not isinstance(value, dict):
        return value
    if value and set(value) == set(range(1, len(value) + 1)):
        return [json_value(value[i]) for i in range(1, len(value) + 1)]
    return {k: json_value(v) for k, v in value.items()}


class Peer:
    def __init__(self, server, source=None, allow_admin=False, version="2.1.25"):
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.g = self.lua.globals()
        self.packets = []
        self.reads = []
        self.g.module_dir = (PROJECT / "mod").as_posix()
        self.g.to_json = lambda v: json.dumps(json_value(plain(v)), separators=(",", ":"))
        self.g.from_json = lambda v: self.lua.table_from(json.loads(v), recursive=True)
        self.g.physical_send = lambda port, data: self.packets.append((port, json.loads(data)))
        self.g.physical_recv = self.reads.append
        self.g.is_server = server
        self.g.engine_version = source.g.engine_version if source else version
        self.g.gui_fixture = self.lua.execute(Path(__file__).with_name("gui_fixture.lua").read_text(encoding="utf8"))
        self.lua.execute((Path(__file__).parent / "replica.lua").read_text(encoding="utf8"))
        if source:
            self.g.storage = self.lua.table_from(plain(source.g.storage), recursive=True)
            self.g.settings = self.lua.table_from(plain(source.g.settings), recursive=True)
            self.g.game.tick = source.g.game.tick
            self.g.multiplayer = True
        else:
            if allow_admin:
                self.g.settings["global"]["fed-map-admin-profiles"] = self.lua.table_from({"value": True})
            self.g.initialize()

    def deliver(self, message, source=0, port=61344):
        self.g.deliver(json.dumps(message), source, port)

    def hello(self):
        return next(p for _, p in reversed(self.packets) if p["kind"] == "hello")

    def confirm(self, session, source):
        h = self.hello()
        nonce = uuid.uuid4().hex
        self.deliver(dict(v=1, kind="challenge", world=h["world"], boot=h["boot"], challenge=nonce), source)
        echo = self.hello()
        assert echo["challenge"] == nonce and echo["open"]
        self.deliver(ready(echo, session), source)


def ready(h, session):
    return dict(v=1, kind="ready", status="ready", world=h["world"], worldId="world-1",
                boot=h["boot"], challenge=h.get("challenge"), session=session,
                roles=dict(tactic="ready", operation="ready", brain="off"),
                profiles=["permitted"])


class ReplicaTest(unittest.TestCase):
    def test_multiplayer_transport_version_boundaries(self):
        for version,console in (("2.0.77",True),("2.1.7",True),("2.1.9",True),
                                ("2.1.10",True),("2.1.24",True),("2.1.25",False),("2.1.26",False)):
            with self.subTest(version=version):
                peer=Peer(True,version=version)
                peer.g.advance(1)
                self.assertEqual(peer.reads,[1])
                self.assertNotIn("replyTransport",peer.hello())
                peer.g.convert_to_multiplayer()
                peer.g.advance(2)
                self.assertEqual(peer.hello().get("replyTransport"),"rcon" if console else None)
                self.assertEqual(peer.reads,[1] if console else [1,0])

    def test_2077_multiplayer_receives_only_server_console_input(self):
        host=Peer(True, version="2.0.77")
        host.g.convert_to_multiplayer()
        host.g.advance(1)
        self.assertEqual(host.reads, [])
        hello=host.hello()
        self.assertEqual(hello["replyTransport"], "rcon")
        nonce="c"*32
        packet=dict(v=1,kind="challenge",world=hello["world"],boot=hello["boot"],challenge=nonce)
        host.deliver(packet)
        self.assertIsNone(host.g.storage.fed_link.ticket)
        host.g.console_input(json.dumps(packet), 1)
        self.assertIsNone(host.g.storage.fed_link.ticket)
        host.g.console_input(json.dumps(packet), None)
        self.assertEqual(host.hello()["challenge"], nonce)
        host.g.console_input(json.dumps(ready(host.hello(), "session")), None)
        self.assertEqual(host.g.storage.fed_link.session,"session")
        guest=Peer(False,source=host)
        for p in (host,guest):
            p.g.join()
            p.g.advance(15)
            p.g.observe()
        observed=next(p for _,p in host.packets if p["kind"]=="observe")
        choice=dict(kind="choice",option="hold",**{k:observed[k] for k in
                    ("v","world","session","request","role","group","generation")})
        for p in (host,guest):
            p.g.advance(19)
            p.g.console_input(json.dumps(choice), 2)
            self.assertIsNone(p.g.take())
            p.g.console_input(json.dumps(choice), None)
            self.assertEqual(p.g.take(),("hold",3))
            p.g.console_input(json.dumps(choice), None)
            self.assertIsNone(p.g.take())
        self.assertEqual(plain(host.g.storage),plain(guest.g.storage))
        self.assertFalse(guest.packets or guest.reads or host.reads)
        counts = plain(host.g.storage.fed_decision_counts)["tactic"]
        self.assertEqual((counts["requested"], counts["received"], counts["taken"]), (1, 1, 1))
        self.assertEqual(counts.get("applied", 0), 0)
        self.assertEqual(counts["rejected_reply"], 1)
        self.assertEqual(counts["round_trip_ticks"], {1: 4})

    def test_only_safe_brain_detail_reaches_map(self):
        peer = Peer(True)
        peer.g.advance(1)
        peer.confirm("details", 1)
        message = ready(peer.hello(), "details")
        message["brainStatus"] = "unavailable"
        for detail, expected in (("http-503", "http-503"), ("response-truncated", "response-truncated"),
                                 ("stale-front", "stale-front"), ("canceled", "canceled"),
                                 ("example private response text", None), ("http-503-more", None)):
            peer.deliver(dict(message, brainDetail=detail), 1)
            self.assertEqual(peer.g.storage.fed_link.brainDetail, expected)
        peer.deliver(message, 1)
        self.assertIsNone(peer.g.storage.fed_link.brainDetail)

    def test_liquid_dispatches_one_funded_joint_order(self):
        scene = Path(__file__).with_name("savings_scene.lua").read_text(encoding="utf8")
        for interruption in ("", "two", "target", "alarm", "wallet", "recruit", "rules", "session"):
            with self.subTest(interruption=interruption):
                peer = Peer(True)
                peer.g.convert_to_multiplayer()
                peer.g.advance(1)
                peer.confirm("joint-test", 0)
                peer.lua.execute(scene)
                peer.g.allow_joint_departures()
                peer.g.storage.fed_host_options["fed-brain-profile"] = "off"
                bank = peer.g.storage.fed_director
                parts = 2 if interruption == "two" else 3
                if interruption == "two":
                    peer.g.settings["global"]["fed-difficulty"].value = "hard"
                bank.credits = parts * 60
                peer.g.advance(600)
                menu, = [p for _, p in peer.packets if p["kind"] == "observe" and p["role"] == "operation"]
                action = f"joint:{parts}:60"
                self.assertIn(action, [row["id"] for row in menu["options"]])
                self.assertIn(f"Bank {parts*60}/180", menu["state"])
                self.assertIn("radar 250 HP", menu["state"])
                self.assertIn("No nest alarm", menu["state"])
                self.assertIn("preserve reserves" if interruption == "two" else "simultaneous pressure", menu["state"])
                self.assertIn("wait", [row["id"] for row in menu["options"]])
                self.assertTrue(any(row["id"].startswith("raid:") for row in menu["options"]))
                peer.deliver(dict(v=1, kind="choice", option=action,
                                  **{k: menu[k] for k in ("world", "session", "request", "role", "group", "generation")}))
                peer.g.advance(615)
                self.assertEqual((bank.spent, bank.operations), (60, 1))
                self.assertEqual(peer.g.storage.fed_decision_counts.operation.applied, 1)
                peer.g.arrive_at_muster()
                if interruption == "target":
                    peer.g.lose_front()
                elif interruption == "alarm":
                    peer.g.alarm_first_nest()
                elif interruption == "wallet":
                    bank.credits -= 1
                elif interruption == "recruit":
                    peer.lua.execute("local _,u=next(storage.fed_combat.joint.legs[1].roster); u.valid=false")
                elif interruption == "rules":
                    peer.g.storage.fed_generation += 1
                elif interruption == "session":
                    peer.g.storage.fed_link.session = "rejoined"
                completes = interruption in ("", "two")
                start = 615 + 300*(parts-1) + 90
                for tick in range(630, start + 1, 15):
                    if tick % 120 == 0:
                        peer.deliver(ready(peer.hello(), "joint-test"))
                    peer.g.advance(tick)
                    peer.g.arrive_at_muster()
                    if completes:
                        expected = min(parts, 1 + (tick - 615)//300)
                        self.assertEqual((bank.spent, bank.operations), (60*expected, expected))
                        if tick == start - 15:
                            rows = peer.lua.eval("require('field.engagements').status")().operations
                            self.assertTrue(all(r.phase == "muster" for r in rows.values()))
                self.assertIsNone(peer.g.storage.fed_combat.joint)
                self.assertEqual((bank.spent, bank.operations), (parts*60, parts) if completes else (60, 1))
                if completes:
                    self.assertEqual(bank.credits, 0)
                    self.assertGreaterEqual(len(set(menu["fronts"])), parts)
                    self.assertLessEqual(len(menu["fronts"]), 3)
                    joint_label = next(row["label"] for row in menu["options"] if row["id"] == action)
                    self.assertIn("/".join("F"+str(i) for i in range(1,parts+1)), joint_label)
                    trace = list(plain(peer.g.storage.fed_campaign_orders).values())
                    self.assertEqual({r["order"] for r in trace}, {menu["request"]})
                    self.assertEqual({r["selected"] for r in trace}, {action})
                    self.assertEqual(len({r["group"] for r in trace}), parts)
                    self.assertTrue(all(r["departure"] >= r["tick"] and r["recruits"] == 60 for r in trace))
                    self.assertEqual(set(plain(bank.booked).values()), {60})
                    rows = peer.lua.eval("require('field.engagements').status")().operations
                    self.assertEqual(len({r.base_target_id for r in rows.values()}), parts)
                    self.assertTrue(all(r.phase == "objective" and r.order_tick == start for r in rows.values()))
                    self.assertEqual(len({r.joint_order for r in rows.values()}), 1)
                    self.assertTrue(all(r.joint_order for r in rows.values()))

    def test_liquid_can_bank_and_release_joint_operation_without_brain(self):
        peer = Peer(True)
        peer.g.convert_to_multiplayer()
        peer.g.advance(1)
        peer.confirm("local-reserve", 0)
        peer.lua.execute(Path(__file__).with_name("savings_scene.lua").read_text(encoding="utf8"))
        peer.g.storage.fed_host_options["fed-brain-profile"] = "off"
        bank, link = peer.g.storage.fed_director, peer.g.storage.fed_link
        bank.credits = 90
        peer.g.advance(600)
        menu, = [p for _,p in peer.packets if p["kind"] == "observe" and p["role"] == "operation"]
        choice = "save-fronts:180"
        self.assertIn(choice, [row["id"] for row in menu["options"]])
        peer.deliver(dict(v=1, kind="choice", option=choice,
                          **{k: menu[k] for k in ("world","session","request","role","group","generation")}))
        peer.g.advance(615)
        self.assertEqual((link.savings.points, link.plan.author), (180, "liquid"))
        peer.g.advance(660)
        self.assertEqual(bank.spent, 0)
        bank.credits = 180
        peer.g.advance(720)
        funded, = [p for _,p in peer.packets if p["kind"] == "observe" and p["tick"] == 720]
        self.assertIn("joint:3:60", [row["id"] for row in funded["options"]])
        self.assertFalse(any(p.get("role") == "plan" for _,p in peer.packets))
        self.assertIsNone(link.savings)

    def test_focus_revalidates_joint_legs_and_leaves_other_fronts_available(self):
        peer=Peer(True)
        peer.g.convert_to_multiplayer()
        peer.g.advance(1)
        peer.confirm("focused-joint",0)
        peer.lua.execute(Path(__file__).with_name("savings_scene.lua").read_text(encoding="utf8"))
        peer.g.storage.fed_director.credits=180
        peer.g.storage.fed_host_options["fed-brain-profile"]="off"
        peer.g.advance(600)
        menu=next(p for _,p in peer.packets if p.get("role")=="operation")
        self.assertIn("joint:3:60",[r["id"] for r in menu["options"]])
        # A scout confirms a second, reachable target while the old joint ticket is in flight.
        peer.lua.execute("""local n,t=alternate_first_front()
            local sector=require('field.contact_map').sector(n.position)
            local v={id='raid:1:1101',label='Alternate radar',kind='objective',nest=n,target=t,capacity=4}
            require('campaign.directives').accept(storage.fed_link,'focus:1101',storage.fed_generation,602,sector,
                {focus=v},'mother-brain','test-plan')""")
        peer.deliver(dict(v=1,kind="choice",option="joint:3:60",**{k:menu[k] for k in ("world","session","role","group","request","generation")}))
        peer.g.advance(615)
        self.assertEqual(peer.g.storage.fed_director.spent,0)
        self.assertEqual(peer.g.storage.fed_link.last_constraint.reason,"competing-focus")
        peer.g.storage.fed_combat.offer=1
        peer.g.advance(660)
        live=next(p for _,p in peer.packets if p.get("role")=="operation" and p["tick"]==660)
        choices=[r["id"] for r in live["options"]]
        self.assertIn("raid:1:1101",choices)
        self.assertTrue(any(c.endswith(":1002") or c.endswith(":1003") for c in choices))

    def test_brain_reserve_still_pays_for_emergency_defense(self):
        peer=Peer(True)
        peer.g.convert_to_multiplayer()
        peer.g.advance(1)
        peer.confirm("emergency",0)
        peer.lua.execute(Path(__file__).with_name("savings_scene.lua").read_text(encoding="utf8"))
        peer.g.allow_joint_departures()
        bank=peer.g.storage.fed_director
        peer.g.advance(590)
        bank.credits=12
        peer.lua.execute("""require('campaign.directives').accept(storage.fed_link,'reserve',storage.fed_generation,
            590,'nauvis/0,0',nil,'mother-brain','defense-floor')""")
        bank.credits=6
        peer.g.alarm_first_nest()
        peer.g.alarm_first_nest()
        peer.g.advance(600)
        menu=next(p for _,p in peer.packets if p.get("role")=="operation")
        defend=next(r["id"] for r in menu["options"] if r["id"].startswith("defend:"))
        peer.deliver(dict(v=1,kind="choice",option=defend,**{k:menu[k] for k in ("world","session","role","group","request","generation")}))
        peer.g.advance(615)
        self.assertGreater(bank.spent,0)
        self.assertLess(bank.credits,peer.g.storage.fed_link.plan.reserve_floor)

    def test_funded_strategy_rechecks_before_releasing_liquid(self):
        scene = Path(__file__).with_name("savings_scene.lua").read_text(encoding="utf8")
        for initial, option, lose_target, fund_early in ((90, "save-fronts:180", False, False),
                                                         (90, "save-fronts:180", True, False),
                                                         (8, "save:12", False, False),
                                                         (8, "save:12", False, True)):
            with self.subTest(option=option, lose_target=lose_target, fund_early=fund_early):
                peer = Peer(True)
                peer.g.convert_to_multiplayer()
                peer.g.advance(1)
                session = "3d4dc6269cc84ae9a48ff38f42a530e9"
                peer.confirm(session, 0)
                peer.g.nearby_donors = option == "save:12"
                peer.lua.execute(scene)
                bank, link = peer.g.storage.fed_director, peer.g.storage.fed_link
                bank.credits = initial

                def heartbeat():
                    packet = ready(peer.hello(), session)
                    packet["roles"]["brain"] = packet["brainStatus"] = "ready"
                    peer.deliver(packet)

                def requests(role, since=0):
                    return [p for _, p in peer.packets if p["kind"] == "observe" and
                            p["role"] == role and p["tick"] >= since]

                def choose(request, choice):
                    self.assertIn(choice, [row["id"] for row in request["options"]])
                    peer.deliver(dict(v=1, kind="choice", option=choice,
                                      **{k: request[k] for k in ("world", "session", "request", "role", "group", "generation")}))

                heartbeat()
                peer.g.advance(600)
                plan, = requests("plan")
                if option == "save-fronts:180":
                    selected = next(row for row in plan["options"] if row["id"] == option)
                    self.assertIn("3 observed fronts", selected["label"])
                peer.g.advance(645)
                pending, = requests("operation")
                # Use a different actual origin from the saved sector. Liquid had
                # already received its menu during the slower strategy request.
                foreign = next(row["id"] for row in pending["options"] if row["id"].startswith("raid:") and
                               peer.g.raid_sector(row["id"]) != plan["sector"])
                choose(pending, foreign)
                choose(plan, option)
                if fund_early:
                    bank.credits = 12
                peer.g.advance(660)
                self.assertEqual((bank.spent, link.savings.points), (0, int(option.split(":")[1])))
                if lose_target:
                    peer.g.lose_front()
                elif option == "save-fronts:180":
                    bank.credits = link.savings.points - 1
                peer.g.advance(720)
                self.assertEqual(bank.spent, 0)
                if not fund_early:
                    self.assertFalse(requests("plan", 660))
                if lose_target:
                    self.assertIsNone(link.savings, "physically impossible three-front promise persisted")
                    continue
                self.assertIsNotNone(link.savings)
                bank.credits = link.savings.points
                for tick in range(780, 1621, 60):
                    heartbeat()
                    peer.g.advance(tick)
                    if requests("plan", 660):
                        break
                    self.assertFalse(requests("operation", 660), "Liquid could spend the reserved points first")
                wake, = requests("plan", 660)
                self.assertIn("Budget " + str(bank.credits) + ".", wake["state"])
                if option == "save:12":
                    self.assertEqual(wake["sector"], plan["sector"])
                heartbeat()
                peer.g.advance(wake["tick"] + 60)
                self.assertFalse(requests("operation", 660), "a slow review let Liquid spend the funded reservation")
                choose(wake, "pressure")
                for tick in range(peer.g.game.tick + 15, peer.g.game.tick + 901, 15):
                    if tick % 120 == 0:
                        heartbeat()
                    peer.g.advance(tick)
                    if requests("operation", wake["tick"]):
                        break
                released, = requests("operation", wake["tick"])
                self.assertTrue(any(row["id"].startswith("raid:") for row in released["options"]))

    def test_opted_in_admin_can_select_only_advertised_profile(self):
        host = Peer(True, allow_admin=True)
        host.g.convert_to_multiplayer()
        host.g.advance(1)
        host.confirm("opted-in", 0)
        guest = Peer(False, host)
        for peer in (host, guest):
            peer.g.edit_profile(False, "permitted")
            self.assertEqual(peer.g.settings["global"]["fed-brain-profile"].value, "off")
            peer.g.edit_profile(True, "unregistered")
            self.assertEqual(peer.g.settings["global"]["fed-brain-profile"].value, "off")
            peer.g.edit_profile(True, "permitted")
            self.assertEqual(peer.g.settings["global"]["fed-brain-profile"].value, "permitted")
            peer.g.advance(2)
        self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
        self.assertEqual(host.hello()["brain"], "permitted")
        self.assertFalse(guest.packets or guest.reads)

    def test_late_join_reconnect_and_server_authority(self):
        host = Peer(True)
        host.g.advance(1)
        host.confirm("single", 1)
        host.g.convert_to_multiplayer()
        host.g.advance(2)
        handshake = host.hello()
        self.assertTrue(handshake["open"])
        host.confirm("server", 0)
        host.g.advance(8)
        host.g.observe()
        observe = next(p for _, p in reversed(host.packets) if p["kind"] == "observe")
        # Factorio sends a save snapshot to the joining participant. Only that
        # peer freshly loads the mod; the host continues the same simulation.
        for n in (9, 20):
            guest = Peer(False, host)
            for machine in (host, guest):
                machine.g.join()
                machine.g.advance(n)
            self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
            self.assertEqual(host.g.storage.fed_link.session, "server")
            self.assertFalse(guest.packets or guest.reads, "guest attempted physical host I/O")
            wrong = dict(v=1, kind="choice", world="world-1", session="server", role="tactic",
                         request=observe["request"], group="7", generation=3, option="hold")
            for machine in (host, guest):
                machine.deliver(wrong, 2)
                self.assertIsNone(machine.g.take())
                machine.g.foreign_edit()
                self.assertEqual(machine.g.settings["global"]["fed-brain-profile"].value, "off")
                self.assertEqual(machine.g.settings["global"]["fed-host-port"].value, 61344)
            self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
        for machine in (host, guest):
            machine.deliver(wrong)
            self.assertEqual(machine.g.take(), ("hold", 3))
        # An old initial HELLO can cause the host to issue an unsolicited
        # challenge. Neither a running server nor a newly joined client echoes it.
        count = len(host.packets)
        replay = dict(v=1, kind="challenge", world="world-1", boot=handshake["boot"], challenge=uuid.uuid4().hex)
        for machine in (host, guest):
            machine.deliver(replay)
        self.assertEqual(len(host.packets), count)
        # After a real lease expiration, the host can prove a fresh session for
        # the saved world. A delayed former status cannot revoke that session.
        resume = dict(replay, challenge=uuid.uuid4().hex, expiredSession="server")
        for machine in (host, guest):
            machine.deliver(resume)
        echo = host.hello()
        self.assertFalse(echo["open"])
        self.assertEqual(echo["challenge"], resume["challenge"])
        for machine in (host, guest):
            machine.deliver(ready(echo, "resumed"))
            machine.deliver(ready(handshake, "server"))
            self.assertEqual(machine.g.storage.fed_link.session, "resumed")
            machine.g.server_profile()
            self.assertEqual(machine.g.settings["global"]["fed-brain-profile"].value, "permitted")
            machine.g.advance(21)
        self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
        self.assertFalse(guest.packets or guest.reads)
        self.assertEqual(host.hello()["brain"], "permitted")
        self.assertIn(0, host.reads)


    def test_crowded_strategy_packet_retains_every_feasible_option(self):
        peer = Peer(True)
        peer.g.convert_to_multiplayer()
        peer.g.advance(1)
        peer.confirm("b" * 32, 0)
        peer.lua.execute("""
            local options={}
            for i=1,8 do options[i]={id='research-'..i,label=('Develop brood for this approach '):rep(5)} end
            assert(require('inference.map_session').request('plan','front',1,90,1800,
              ('Budget 90, 180 animals confirmed on three fronts. '):rep(9),options,'nauvis/0,0'))
        """)
        packet = next(p for _, p in reversed(peer.packets) if p["kind"] == "observe")
        self.assertEqual([o["id"] for o in packet["options"]], [f"research-{i}" for i in range(1, 9)])
        self.assertLessEqual(len(json.dumps(packet, separators=(",", ":")).encode()), 1200)

    def test_balanced_front_text_and_unavailable_brain_leave_local_role_running(self):
        peer = Peer(True)
        peer.g.convert_to_multiplayer()
        peer.g.advance(1)
        peer.confirm("1" * 32, 0)
        peer.lua.execute("""
            local bridge=require('inference.map_session')
            local options,fronts,facts,description={},{},{},{}
            for i=1,3 do
              fronts[i]='nauvis/'..i..',0'
              facts[i]='F'..i..' T'..i..' observed on the route yesterday; '..('d'):rep(300)
              description[i]='F'..i..' goal'..i..' '..('e'):rep(200)
            end
            for i=1,8 do options[i]={id='campaign-'..i,label=('checked approach '):rep(9)} end
            local state='Budget 90. Ready 60.'
            local grid={'?????.....#####','?????.....#####','?????.....#####','?????.....#####','?????.....#####'}
            assert(bridge.request('plan','front',1,30,1800,state,options,fronts[1],grid,facts,nil,fronts,'F1/F2/F3',description))
            bridge.cancel('plan','front')
            storage.fed_link.brainStatus='credentials-unavailable'
            assert(not bridge.request('plan','front',1,40,1800,state,options,fronts[1]))
            assert(bridge.request('operation','front',1,40,180,state,options,fronts[1]))
        """)
        plan,local = [p for _,p in peer.packets if p["kind"]=="observe"]
        self.assertEqual(local["role"],"operation")
        self.assertLessEqual(len(json.dumps(plan,separators=(",",":")).encode()),1200)
        self.assertEqual(len(plan["fronts"]),3)
        for i in range(1,4):
            self.assertIn(f"F{i} goal{i}",plan["state"])
            self.assertIn(f"T{i} observed",plan["state"])

    def test_scout_loop_state_matches_in_two_vms(self):
        # Separate VMs lay out memory and hash strings differently, so any
        # decision that depends on table iteration order makes the states differ.
        scene = Path(__file__).with_name("scout_scene.lua").read_text(encoding="utf8")
        states = []
        for padding in (0, 5000):
            lua = LuaRuntime(unpack_returned_tuples=True)
            g = lua.globals()
            g.module_dir = (PROJECT / "mod").as_posix()
            g.qa_dir = Path(__file__).parent.as_posix()
            lua.execute(f"padding={{}} for i=1,{padding} do padding[i]={{tostring(i)}} end")
            lua.execute(scene)
            combat = g.storage.fed_combat
            base = combat.bases[combat.nests[1].base]
            self.assertEqual(len(base.book.lost_routes), 2)
            self.assertEqual(len(base.members), 2)
            self.assertEqual(len(list(combat.bases.items())), 2)
            self.assertEqual(g.storage.fed_brood.stock_size, 3)
            states.append(g.snapshot())
        self.assertEqual(states[0], states[1])

    def test_map_rule_change_releases_the_previous_mobilization_roster(self):
        peer = Peer(True)
        peer.lua.execute("""
            local link=storage.fed_link
            link.savings={points=180}
            link.mobilization={session='previous',areas={{roster={4,8,12}}}}
            require('inference.map_session').rules_changed()
            assert(not link.savings and not link.mobilization and not next(link.pending))
        """)


if __name__ == "__main__":
    unittest.main()
