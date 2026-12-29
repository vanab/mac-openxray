// Standalone tests against the pinned VM. No game files, renderer or save required.
#include <lua.hpp>
#include "CSBridge.h"
#include "CSLogic.h"
#include <array>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <string>

namespace
{
struct Point
{
    int x;
    const Point& game_point() const { return *this; }
    float distance_to(const Point& other) const { return std::abs(x - other.x) * .5f; }
};

struct Graph
{
    Point points[32]{};
    Graph()
    {
        for (int i = 0; i < 32; ++i)
            points[i].x = i;
    }
    bool valid_vertex_id(int x) const { return x >= 0 && x < 32; }
    const Point* vertex(int x) const { assert(valid_vertex_id(x)); return points + x; }
};

int solve(lua_State* L)
{
    static const Graph graph;
    return CSSquadTasks::solve(L, graph);
}

void simulation()
{
    lua_State* L = luaL_newstate();
    assert(L);
    luaL_openlibs(L);
    lua_register(L, "assign", solve);
    lua_register(L, "front", CSSquadTasks::sortFront);
    int status = luaL_dostring(L, R"lua(
        math.randomseed(41510)
        local function less(a,b) return a.value < b.value end
        for n = 0,256 do
            local t, ref = {}, {}
            for i = 1,n do
                t[i] = {value=math.random(0,7), id=i}
                ref[i] = t[i]
            end
            table.sort(ref,less)
            assert(front(t))
            for i,v in ipairs(ref) do assert(v == t[i]) end
        end
        local t = {{value=3},{value=1},{}}
        assert(not front(t) and t[1].value == 3)
        for i=1,257 do t[i]={value=258-i} end
        assert(not front(t) and t[1].value == 257)

        -- Independent reference using this VM's real table.sort, one list per goal.
        local function reference(origins, goals)
            local rows, result = {}, {}
            for j=3,#goals,3 do
                local list = {}
                for i=3,#origins,3 do
                    if origins[i-1] == goals[j-1] then
                        local distance = math.abs(origins[i-2]-goals[j-2])*.5
                        list[#list+1] = {value=distance+origins[i], index=i/3}
                    end
                end
                if #list > 0 then
                    table.sort(list,less)
                    rows[#rows+1] = {list=list, index=j/3, room=goals[j]}
                end
            end
            local any = #rows > 0
            while #rows > 0 do
                table.sort(rows,function(a,b) return a.list[1].value < b.list[1].value end)
                local chosen = rows[1]
                if chosen.room > 0 then
                    local id = chosen.list[1].index
                    result[#result+1] = id
                    result[#result+1] = chosen.index
                    chosen.room = chosen.room - 1
                    for j=#rows,1,-1 do
                        local row, idx = rows[j], nil
                        for i,s in ipairs(row.list) do
                            if s.index == id then idx = i break end
                        end
                        table.remove(row.list,idx)
                        if #row.list == 0 or row.room <= 0 and j == 1 then table.remove(rows,j) end
                    end
                else
                    table.remove(rows,1)
                end
            end
            return result,any
        end
        for trial=1,1500 do
            local function sample(n,lo,hi)
                local data = {}
                for k=1,n do
                    data[3*k-2] = math.random(0,31)
                    data[3*k-1] = math.random(0,trial%4)
                    data[3*k] = math.random(lo,hi)
                end
                return data
            end
            local a=sample(math.random(0,25),0,1)
            local b=sample(math.random(0,35),-2,5)
            local want, any = reference(a,b)
            local got, visited = assign(a,b)
            assert(visited == any and #got == #want)
            for i,id in ipairs(want) do assert(got[i] == id) end
        end
        assert(not assign({0,1},{}))
        assert(not assign({32,1,0},{}))
        assert(not assign({0,1.5,0},{}))
        assert(not assign({true,1,0},{}))
        assert(not assign({},{0,1,0/0}))
        assert(not assign(nil,nil))
        local batch = {}
        for i=1,512*3 do batch[i]=0 end
        assert(assign(batch,{}))
        batch[#batch+1],batch[#batch+2],batch[#batch+3]=0,0,0
        assert(not assign(batch,{}) and not assign({},batch))
    )lua");
    if (status)
        std::fprintf(stderr, "%s\n", lua_tostring(L, -1));
    assert(!status);
    lua_close(L);
}

void scripts()
{
    lua_State* L = luaL_newstate();
    assert(L);
    luaL_openlibs(L);
    lua_register(L, "xr_cs_assign", solve);
    std::string checks = CSScripts::helpers;
    checks += R"lua(
        sim_board = {sim_level_cluster={a=1,b=2}}
        local point={id=101,smart_level="a",m_game_vertex_id=1}
        local other={id=102,smart_level="a",m_game_vertex_id=10}
        local target={cap=2,num=1,smart=point}
        local team={squad_target_cache={scripted=808},target_smart_value={target},
                    board={smarts={{smrt=point},{smrt=other}}}}
        local squads={{smart_id=1,squad_id="moving",current_action={name="walk",dest_smrt_id=2}},
                      {smart_id=1,squad_id="idle"}}
        assert(xr_assign(team,squads))
        assert(team.squad_target_cache.scripted == 808 and team.squad_target_cache.idle == 101)
        assert(team.squad_target_cache.moving == nil and target.num == 2)
        point.m_game_vertex_id = 99
        assert(not xr_assign(team,squads) and target.num == 2)

        local tick=0
        function time_global() return tick end
        local condition, call
        db={actor={}}
        level={add_call=function(when,action)
            assert(not condition and not call)
            condition,call=when,action
        end}
        local owner
        function alife() return {object=function(_,id) if id==7 then return owner end end} end
        local function advance()
            assert(not condition())
            tick=tick+1
            assert(condition())
            local fn=call
            call,condition=nil,nil
            fn()
        end
        local function wave(n,player,limit,community)
            local f={player_name=player or "monster",board={simulation_started=true},id=7,
                     community_player=community,last_spawn_time=1,n=0,refreshes=0}
            function f:refresh() self.refreshes=self.refreshes+1 end
            owner=f
            local function spawn(lo,hi)
                for i=lo,hi do
                    if limit and f.n>=limit then return false end
                    assert(i==f.n+4)
                    f.n=f.n+1
                end
                return true
            end
            local queued=xr_wave(f,4,3+n,2,spawn)
            assert(queued == (call ~= nil))
            return f
        end
        for n=1,50 do
            local f=wave(n)
            assert((n<5 and not call) or (n>=5 and f.n==2))
            while call do
                local before=f.n
                assert(before<n-1 and f.last_spawn_time==1)
                advance()
                assert(f.n>before and f.n<=before+2)
            end
            assert(f.n==n)
            if n>=5 then assert(f.refreshes==1 and f.last_spawn_time==2) end
        end
        assert(wave(18,"stalker").n==18 and not call)
        assert(wave(18,"monster",nil,true).n==18 and not call)
        assert(wave(10,nil,0).n==0 and not call)
        local blocked=wave(10,nil,5)
        while call do advance() end
        assert(blocked.n==5 and blocked.last_spawn_time==2)
        local old=wave(10)
        db.actor={}
        advance()
        assert(not call and old.n==2 and old.last_spawn_time==1)
        old=wave(10)
        owner=nil
        advance()
        assert(not call and old.n==2)
        old=wave(10)
        old.board.simulation_started=false
        advance()
        assert(not call and old.n==2 and old.refreshes==0)
        old=wave(10)
        owner={id=7}
        advance()
        assert(not call and old.n==2 and old.refreshes==0)
        old=wave(10)
        old.last_spawn_time=100
        advance()
        assert(not call and old.n==2 and old.last_spawn_time==100)
    )lua";
    int status = luaL_dostring(L, checks.c_str());
    if (status)
        std::fprintf(stderr, "%s\n", lua_tostring(L, -1));
    assert(!status);
    lua_close(L);
}

// The VM must keep working if the optional address hints cannot grow.
struct Memory
{
    size_t live = 0;
    size_t fail = 0;
    bool rejected = false;
    static void* allocate(void* userdata, void* p, size_t oldSize, size_t size)
    {
        auto& state = *static_cast<Memory*>(userdata);
        if (size && state.fail == size && !state.rejected)
        {
            state.rejected = true;
            return nullptr;
        }
        if (!size)
            std::free(p);
        void* out = size ? std::realloc(p, size) : nullptr;
        assert(!size || out);
        assert(state.live >= oldSize);
        state.live = state.live - oldSize + size;
        return out;
    }
};

struct Finalizers
{
    int next, count = 0;
    bool nested = false;
    static int run(lua_State* L)
    {
        auto& events = *static_cast<Finalizers*>(lua_touserdata(L, lua_upvalueindex(1)));
        const int id = *static_cast<int*>(lua_touserdata(L, 1));
        if (id == -1)
        {
            assert(!events.nested);
            events.nested = true;
            return 0;
        }
        assert(id == events.next--);
        ++events.count;
        if (id == 17)
        {
            lua_pushvalue(L, 1);
            lua_setglobal(L, "resurrected");
        }
        if (id == 8)
        {
            *static_cast<int*>(lua_newuserdata(L, sizeof(int))) = -1;
            assert(lua_getmetatable(L, 1));
            lua_setmetatable(L, -2);
        }
        return 0;
    }
};

void collect(int count, size_t fail, bool incremental)
{
    Memory memory;
    Finalizers events{count};
    lua_State* L = lua_newstate(Memory::allocate, &memory);
    assert(L);
    lua_gc(L, LUA_GCSTOP, 0);
    lua_newtable(L);
    lua_pushlightuserdata(L, &events);
    lua_pushcclosure(L, Finalizers::run, 1);
    lua_setfield(L, 1, "__gc");
    lua_newtable(L);
    lua_newtable(L);
    lua_pushliteral(L, "v");
    lua_setfield(L, -2, "__mode");
    lua_setmetatable(L, 2);
    memory.fail = fail;
    for (int i = 1; i <= count; ++i)
    {
        if (i % 11 == 0)
        {
            lua_newuserdata(L, sizeof(int)); // No metatable.
            lua_pop(L, 1);
        }
        *static_cast<int*>(lua_newuserdata(L, sizeof(int))) = i;
        lua_pushvalue(L, 1);
        lua_setmetatable(L, -2);
        if (i == 42)
            lua_rawseti(L, 2, 1);
        else
            lua_pop(L, 1);
    }
    assert(!fail || memory.rejected);
    assert(events.count == 0);
    if (incremental)
    {
        assert(!lua_gc(L, LUA_GCSTEPBATCH, 0));
        assert(!lua_gc(L, LUA_GCSTEPBATCH, 1));
        // Neither a burst of allocations nor an explicit step may force a
        // whole finalizer list through one frame.
        assert(events.count < count && lua_gc(L, LUA_GCISRUNNING, 0));
        int cycles = 0;
        while (!lua_gc(L, LUA_GCSTEPBATCH, 17))
        {
            ++cycles;
            assert(cycles < 1000000);
        }
    }
    else
        lua_gc(L, LUA_GCCOLLECT, 0);
    assert(events.count == count);
    lua_rawgeti(L, 2, 1);
    assert(lua_isnil(L, -1));
    lua_pop(L, 1);
    lua_getglobal(L, "resurrected");
    assert(lua_isuserdata(L, -1) && *static_cast<int*>(lua_touserdata(L, -1)) == 17);
    lua_pop(L, 1);
    lua_pushnil(L);
    lua_setglobal(L, "resurrected");
    lua_gc(L, LUA_GCCOLLECT, 0);
    lua_gc(L, LUA_GCCOLLECT, 0);
    assert(events.nested && events.count == count);
    lua_close(L);
    assert(memory.live == 0);
}

// Keep two independent VMs alive while replacing a subset of their roots.
// The surviving userdata move through many compactions of the address hints.
struct WorkingSet
{
    static constexpr int slots = 1024;
    Memory memory;
    lua_State* L = lua_newstate(Memory::allocate, &memory);
    std::array<int, slots> expected{};
    int created = 0;
    int released = 0;

    WorkingSet()
    {
        assert(L);
        lua_newtable(L);
        lua_pushlightuserdata(L, this);
        lua_pushcclosure(L, [](lua_State* L) {
            auto& vm = *static_cast<WorkingSet*>(lua_touserdata(L, lua_upvalueindex(1)));
            ++vm.released;
            return 0;
        }, 1);
        lua_setfield(L, 1, "__gc");
        lua_newtable(L);
    }

    void replace(int round)
    {
        for (int i = 0; i < slots; ++i)
        {
            if (round && (i + round) % 3)
                continue;
            expected[i] = ++created;
            *static_cast<int*>(lua_newuserdata(L, sizeof(int))) = expected[i];
            lua_pushvalue(L, 1);
            lua_setmetatable(L, -2);
            lua_rawseti(L, 2, i + 1);
        }
        lua_gc(L, LUA_GCSTEPBATCH, 4);
        if (round % 7 == 0)
        {
            lua_gc(L, LUA_GCCOLLECT, 0);
            lua_gc(L, LUA_GCCOLLECT, 0);
            assert(created - released == slots);
        }
        for (int i = 0; i < slots; ++i)
        {
            lua_rawgeti(L, 2, i + 1);
            assert(lua_isuserdata(L, -1));
            assert(*static_cast<int*>(lua_touserdata(L, -1)) == expected[i]);
            lua_pop(L, 1);
        }
    }

    WorkingSet(const WorkingSet&) = delete;
    WorkingSet& operator=(const WorkingSet&) = delete;
    ~WorkingSet()
    {
        lua_close(L);
        assert(released == created && memory.live == 0);
    }
};
} // namespace

int main()
{
    simulation();
    scripts();
    collect(530000, 0, false); // Exceeds the per-VM hint limit.
    collect(30000, 0, true);
    collect(5000, 256 * sizeof(uintptr_t), false);
    collect(5000, 512 * sizeof(uintptr_t), true);
    {
        WorkingSet first, second;
        for (int i = 0; i < 96; ++i)
        {
            first.replace(i);
            if (i % 2 == 0)
                second.replace(i / 2);
        }
    }
    std::puts("Simulation and Lua GC tests passed");
}
