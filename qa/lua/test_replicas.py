"""Exercise the ordinary mod lifecycle in two isolated Lua 5.2 VMs."""
import json
import sys
import unittest
import uuid
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PROJECT / "out" / "lua-python"))
from lupa.lua52 import LuaRuntime, lua_type

# The setup of a machine that walks its tables the other way round.
DESCENDING = "dofile(qa_dir..'/descending_pairs.lua')"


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

    def test_brain_reserve_still_pays_for_emergency_defense(self):
        peer=Peer(True)
        peer.g.convert_to_multiplayer()
        peer.g.advance(1)
        peer.confirm("emergency",0)
        peer.lua.execute(Path(__file__).with_name("savings_scene.lua").read_text(encoding="utf8"))
        peer.g.allow_departures()
        bank=peer.g.storage.fed_director
        peer.g.advance(620)
        bank.credits=12
        peer.lua.execute("""require('campaign.directives').accept(storage.fed_link,'reserve',storage.fed_generation,
            620,'nauvis/0,0',nil,'mother-brain','defense-floor')""")
        bank.credits=6
        peer.g.alarm_first_nest()
        peer.g.alarm_first_nest()
        peer.g.advance(630)
        menu=next(p for _,p in peer.packets if p.get("role")=="operation")
        defend=next(r["id"] for r in menu["options"] if r["id"].startswith("defend:"))
        peer.deliver(dict(v=1,kind="choice",option=defend,**{k:menu[k] for k in ("world","session","role","group","request","generation")}))
        peer.g.advance(645)
        self.assertGreater(bank.spent,0)
        self.assertLess(bank.credits,peer.g.storage.fed_link.plan.reserve_floor)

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

    def test_question_capacity_matches_on_every_peer(self):
        # The capacity per role comes from the median inference time the host
        # reports in its replies, a synchronized input: two peers fed the same
        # reply packets cap the same questions.
        host = Peer(True)
        host.g.convert_to_multiplayer()
        host.g.advance(1)
        host.confirm("q" * 32, 0)
        guest = Peer(False, host)
        ask = """
            local decisions=require('campaign.wave_decisions')
            local options={{id='mix:3:flood',label='Flood'},{id='mix:3:nests',label="Nests' mix"}}
            local first=decisions.ask('mix',3,options,'mix:3:flood',300,game.tick)
            local second=decisions.ask('mix',4,{{id='mix:4:flood',label='Flood'},{id='mix:4:nests',label="Nests' mix"}},
              'mix:4:flood',300,game.tick)
            return decisions.capacity('operation'),first~=nil,second~=nil
        """
        for machine in (host, guest):
            machine.g.join()
            machine.g.advance(10)
            self.assertEqual(machine.lua.execute(ask), (1, True, False))
        observe = next(p for _, p in reversed(host.packets) if p["kind"] == "observe")
        choice = dict(kind="choice", option="mix:3:nests", medianMs=1250,
                      **{k: observe[k] for k in ("v", "world", "session", "request", "role", "group",
                                                 "generation", "tick", "expires")})
        for machine in (host, guest):
            machine.deliver(choice)
            machine.g.advance(20)
            self.assertEqual(machine.lua.execute("""
                local decisions=require('campaign.wave_decisions')
                return decisions.capacity('operation'),decisions.mix(3,game.tick)
            """), (4, "nests"))
            self.assertEqual(machine.lua.execute(ask)[0], 4)
        self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
        self.assertFalse(guest.packets or guest.reads)
        # A peer that joins after the report caps them alike.
        late = Peer(False, host)
        self.assertEqual(late.lua.execute("return require('campaign.wave_decisions').capacity('operation')"), 4)

    def test_phase_profiler_changes_no_peer(self):
        # The remote call runs on every peer; the flag is saved, so a peer that
        # joins later measures the same slots. A third game never measures.
        host, plainly = Peer(True), Peer(True)
        for machine in (host, plainly):
            machine.g.convert_to_multiplayer()
            machine.g.advance(1)
            machine.confirm("p" * 32, 0)
            machine.g.advance(20)
        host.g.profile_phases(True)
        guest = Peer(False, host)
        for machine in (host, guest, plainly):
            machine.lua.execute("game.forces={enemy={get_evolution_factor=function() return 0 end},neutral={}}")
            machine.g.join()
            machine.g.advance(140)
        self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
        self.assertEqual((host.g.phase_lines, guest.g.phase_lines, plainly.g.phase_lines), (8, 8, 0))
        for machine in (host, guest):
            machine.g.profile_phases(False)
            machine.g.advance(300)
            self.assertEqual(machine.g.phase_lines, 8)
        plainly.g.advance(300)
        self.assertEqual(plain(host.g.storage), plain(guest.g.storage))
        states = [plain(machine.g.storage) for machine in (host, plainly)]
        for state in states:
            state.pop("fed_work", None)
        self.assertEqual(states[0], states[1])

    def machine(self, script, padding, setup=""):
        # One machine of a scene; padding gives its VM another memory layout.
        lua = LuaRuntime(unpack_returned_tuples=True)
        g = lua.globals()
        g.module_dir = (PROJECT / "mod").as_posix()
        g.qa_dir = Path(__file__).parent.as_posix()
        lua.execute(f"padding={{}} for i=1,{padding} do padding[i]={{tostring(i)}} end "
                    f"script={{active_mods={{base='2.1.25'}}}} print=function() end {setup}")
        lua.execute(Path(__file__).with_name(script).read_text(encoding="utf8"), name="@" + script)
        return lua

    def test_scout_loop_state_matches_in_two_vms(self):
        # Separate VMs lay out memory and hash strings differently, so any
        # decision that depends on table iteration order makes the states differ.
        states = []
        for padding in (0, 5000):
            g = self.machine("scout_scene.lua", padding).globals()
            combat = g.storage.fed_combat
            base = combat.bases[combat.nests[1].base]
            self.assertEqual(len(base.book.lost_routes), 2)
            self.assertEqual(len(base.members), 2)
            self.assertEqual(len(list(combat.bases.items())), 2)
            self.assertEqual(g.storage.fed_brood.stock_size, 3)
            states.append(g.snapshot())
        self.assertEqual(states[0], states[1])

    def test_wave_state_matches_in_two_vms_and_after_every_load(self):
        # The second machine runs the same game and walks its tables the other
        # way round. The third loads the save again and again, twice each time,
        # as a client that joins or a game that goes on from its save: nothing
        # may live outside storage. Every checkpoint is the whole storage: waves,
        # breaches, bank, brood, cycle, questions and the book of each base.
        machines = [self.machine("wave_scene.lua", padding, f"function loads(tick) return {loads} end {setup}")
                    for padding, loads, setup in ((0, "0", ""), (5000, "0", DESCENDING),
                                                  (5000, "tick%225==0 and 2 or 0", ""))]
        reached = {key for key, value in machines[0].globals().reached.items() if value}
        self.assertLessEqual({"staging", "holding", "merged", "dispatched", "chain", "split", "called", "regrouping", "home",
                              "breach answered", "breach late", "plan answered", "plan late", "wave answered",
                              "mix answered", "clutch wave", "pause", "commit", "trip probe", "probe home"}, reached)
        runs = [list(m.globals().checkpoints.values()) for m in machines]
        self.assertEqual(len(runs[0]), 24)
        for name in ("fed_waves", "fed_breaches", "fed_director", "fed_brood", "fed_combat", "fed_cycle", "fed_questions"):
            self.assertIn(f'"{name}"={{', runs[0][-1])
        for other in runs[1:]:
            for mine, theirs in zip(runs[0], other, strict=True):
                # The states are long: name the tick, not the difference.
                self.assertTrue(mine == theirs, "the machines differ at tick " + mine.split(" ", 1)[0])

    def test_old_saves_migrate_alike_in_two_vms(self):
        for spec in ("migration_011_spec.lua", "migration_020_spec.lua", "migration_fighters_spec.lua"):
            with self.subTest(spec=spec):
                states = [self.machine(spec, padding, setup).execute(
                    "return dofile(qa_dir..'/canonical.lua')(storage)") for padding, setup in ((0, ""), (5000, DESCENDING))]
                self.assertTrue(states[0] == states[1], "the migrated saves differ")


if __name__ == "__main__":
    unittest.main()
