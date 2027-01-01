import unittest
from pathlib import Path
from lupa import LuaRuntime

MAIN = Path(__file__).resolve().parents[1] / "src/lua/random-event-tracker/main.lua"


class WreckGroupingTests(unittest.TestCase):
    def test_children_are_unique_and_list_keeps_site(self):
        source = MAIN.read_text("utf8")
        block = source[source.index("-- Treasures remain their original tasks"):source.index("local function current_list()")]
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute('D={byid={},ocio_doubloons={"mk_s04eapgp","mk_ea5mdt0z","mk_fyt398pa","mk_w72fff80"}}' + block)
        lua.execute("""
          local seen, sites, count = {}, 0, 0
          for site, children in pairs(D.wreck_children) do
            sites=sites+1
            D.byid[site]={id=site}
            for _,id in ipairs(children) do
              assert(not seen[id]); seen[id]=true
              D.byid[id]={id=id}; count=count+1
              assert(D.wreck_parent[id]==site)
            end
            local list=D.wreck_list(site)
            assert(list[1].id==site and #list==#children+1)
          end
          assert(sites==7 and count==40 and #D.kenton_unassigned==5)
          for _,id in ipairs(D.kenton_unassigned) do assert(not D.wreck_parent[id]) end
          assert(#D.wreck_list("mk_qp0jwx62")==5)
          assert(D.wreck_list("unknown")==nil)
        """)
