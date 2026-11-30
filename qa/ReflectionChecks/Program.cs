using System.Text.Json;
using EnemyDirector.Brain;

static class Checks
{
    static void Assert(bool condition, string detail)
    {
        if (!condition) throw new InvalidOperationException(detail);
    }
    static JsonElement Fight(string node, string parent, int tick, string session="s", string outcome="failure") =>
        JsonSerializer.SerializeToElement(new { kind="episode", world="w",session, id=node,checkpoint=node,parent,sector="east",tick,outcome,
            summary="Six units committed. No confirmed radar hit. Two observed recruit deaths." });
    static JsonElement Plan(string session) => JsonSerializer.SerializeToElement(new { kind="observe", role="plan", request="p",
        world="w",session,sector="east",state="Select one live objective.",options=new[] {new {id="hold",label="Hold units"}} });

    static async Task Main()
    {
        string directory=Directory.CreateTempSubdirectory("enemy-director-reflection-").FullName;
        try
        {
            await using var http=new ChatFixture { Error=false };
            File.WriteAllText(Path.Combine(directory,"profiles.json"),JsonSerializer.Serialize(new[]{
                new {id="approved",baseUrl=http.BaseUrl,model="fixture",timeoutSeconds=2}}));
            long elapsed=0;
            var notices=new System.Collections.Concurrent.ConcurrentQueue<string>();
            using var brain=new BrainService(directory,notices.Enqueue,()=>Interlocked.Read(ref elapsed));
            brain.Begin("w","s","root","approved",true);
            http.Output="{\"id\":\"preserve-reserve\"}";
            Assert(brain.Record(Fight("a","root",1)),"store observed wave");
            await http.WaitForRequest(1);
            Assert(http.LastPath=="/v1/chat/completions" && http.Body.Contains("Two observed recruit deaths") &&
                http.Body.Contains("preserve-reserve") && !http.Body.Contains("repeat-pressure"),"review grounded in allowed failure options");
            for (int n=0;n<100 && !brain.History("east").Contains("preserve-reserve");n++) await Task.Delay(10);
            Assert(brain.History("east").Contains("preserve-reserve"),"persist selected lesson");
            Assert(brain.Record(Fight("a","root",1)),"ack retry");
            http.Output="{\"id\":\"hold\"}";
            Assert(await brain.ChooseAsync(Plan("s"),default)=="hold" && http.Requests==2 && http.Body.Contains("preserve-reserve"),
                "only one review and selected lesson reaches planning context");
            brain.Begin("w","later","a","off",true);
            Assert(brain.Record(Fight("a2","a",2,"later")) && brain.History("east").Contains("preserve-reserve"),
                "similar sector inherits its ancestor's conditional lesson");
            Assert(brain.Record(Fight("changed","a2",3,"later","rebuilt")) && !brain.History("east").Contains("Lesson"),
                "observed sector rebuild clears stale lesson");
            brain.Begin("w","fork","root","approved",true);
            Assert(!brain.History("east").Contains("preserve-reserve"),"reload before evidence excludes future lesson");
            http.Delay=TimeSpan.FromMilliseconds(300);
            http.Output="{\"id\":\"recheck-route\"}";
            Assert(brain.Record(Fight("b","root",2,"fork")),"sibling wave");
            await http.WaitForRequest(3);
            brain.Begin("w","other","a","approved",true);
            await Task.Delay(350);
            Assert(brain.History("east").Contains("preserve-reserve") && !brain.History("east").Contains("recheck-route"),"late result stayed outside active branch");
            brain.Begin("w","again","b","approved",true);
            Assert(!brain.History("east").Contains("Lesson"),"abandoned session never committed lesson");
            Assert(brain.Record(Fight("c","b",3,"again")),"wave for preemption");
            await http.WaitForRequest(4);
            http.Delay=TimeSpan.Zero;
            http.Output="{\"id\":\"hold\"}";
            Assert(await brain.ChooseAsync(Plan("again"),default)=="hold","planner preempts slow review");
            await Task.Delay(350);
            Assert(!brain.History("east").Contains("Lesson"),"preempted review discarded");
            Assert(brain.Record(Fight("cool","c",4,"again")),"wave during planner's recovery window was recorded");
            await Task.Delay(150);
            Assert(http.Requests==5,"a preempted review must not immediately occupy the planner endpoint again");
            Interlocked.Add(ref elapsed,15000);
            http.Output="{\"id\":\"unrecognized-text\"}";
            Assert(brain.Record(Fight("d","cool",5,"again")),"wave with invalid lesson");
            await http.WaitForRequest(6);
            await Task.Delay(100);
            Assert(!brain.History("east").Contains("Lesson") && !brain.History("east").Contains("unrecognized-text"),"invalid output was never persisted");
            brain.Begin("w","offline","d","off",true);
            Assert(brain.Record(Fight("e","d",5,"offline")),"facts still work with profile disabled");
            brain.Begin("w","optout","e","approved",false);
            Assert(brain.Record(Fight("f","e",6,"optout")),"experience disabled");
            await Task.Delay(100);
            Assert(http.Requests==6,"opt-out generated inference");
            brain.Begin("w","burst","root","approved",true);
            http.Delay=TimeSpan.FromMilliseconds(450);
            http.Output="{\"id\":\"recheck-route\"}";
            Assert(brain.Record(Fight("burst0","root",1,"burst")),"first burst episode");
            await http.WaitForRequest(7);
            for (int i=1;i<=30;i++)
                Assert(brain.Record(Fight($"burst{i}",$"burst{i-1}",i+1,"burst")),"facts dropped under review load");
            await Task.Delay(550);
            Assert(http.Requests==7 && brain.History("east").Contains("Reports 31") && !brain.History("east").Contains("Lesson"),
                "burst created a backlog or attached an obsolete review");
            brain.Begin("w","survey-run","root","approved",true);
            http.Delay=TimeSpan.FromMilliseconds(120);
            http.Output="{\"id\":\"confirm-contact\"}";
            var survey=JsonSerializer.SerializeToElement(new {kind="episode",world="w",session="survey-run",
                id="survey",checkpoint="survey",parent="root",sector="north",tick=1,mission="scout",
                outcome="success",summary="Survey delivered. The objective is still standing."});
            Assert(brain.Record(survey),"scout returned");
            await http.WaitForRequest(8);
            Assert(http.Body.Contains("confirm-contact") && !http.Body.Contains("repeat-pressure"),"survey offers scouting lessons");
            Assert(brain.Record(Fight("elsewhere","survey",2,"survey-run","partial")),"unrelated front reported");
            for (int n=0;n<100 && !brain.History("north").Contains("Lesson confirm-contact");n++) await Task.Delay(10);
            Assert(brain.History("north").Contains("Lesson confirm-contact from scout") &&
                !brain.History("east").Contains("Lesson confirm-contact"),"survey lesson survives unrelated episode on same branch");
            brain.Begin("w","outage","root","approved",true);
            http.Delay=TimeSpan.Zero;
            http.Override=_=>(503,new { error="fixture" });
            string parent="root";
            int sequence=0;
            void RecordNext()
            {
                var node="outage-"+(++sequence);
                Assert(brain.Record(Fight(node,parent,sequence,"outage")),"outage evidence saved");
                parent=node;
            }
            foreach (int seconds in new[]{15,30,60,120,120})
            {
                int calls=http.Requests;
                RecordNext();
                await http.WaitForRequest(calls+1);
                for (int n=0;n<100 && brain.Status=="reviewing";n++) await Task.Delay(10);
                Assert(notices.Contains($"brain review deferred_seconds={seconds}"),"bounded review failure diagnostic");
                Interlocked.Add(ref elapsed,seconds*1000-1);
                RecordNext();
                await Task.Delay(30);
                Assert(http.Requests==calls+1,"suppressed repeat review while evidence kept committing");
                Interlocked.Increment(ref elapsed);
            }
            http.Override=null;
            http.Output="{\"id\":\"hold\"}";
            Assert(await brain.ChooseAsync(Plan("outage"),default)=="hold","strategic planner can use a recovering endpoint");
            brain.Begin("w","disabled","root","off",true);
            brain.Begin("w","slow-reviews","root","approved",true);
            http.Delay=TimeSpan.FromSeconds(3);
            int beforeTimeout=http.Requests;
            Assert(brain.Record(Fight("late","root",1,"slow-reviews")),"slow review starts");
            await http.WaitForRequest(beforeTimeout+1);
            for (int n=0;n<350 && brain.Status=="reviewing";n++) await Task.Delay(10);
            Assert(notices.Contains("brain call=review result=timeout"),"review hit the configured endpoint deadline");
            Assert(brain.Record(Fight("kept","late",2,"slow-reviews")),"timeout retains subsequent evidence");
            http.Delay=TimeSpan.Zero;
            Assert(await brain.ChooseAsync(Plan("slow-reviews"),default)=="hold" && http.Requests==beforeTimeout+2,
                "a review timeout defers background calls while the planner immediately uses the recovered endpoint");
            Console.WriteLine("PASS asynchronous review, branch-scoped lesson and priority planning");
        }
        finally { Directory.Delete(directory,true); }
    }
}
