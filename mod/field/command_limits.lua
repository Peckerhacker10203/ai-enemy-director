-- Every walker that recovers a failed command gives it again at most twice,
-- at least 60 ticks after the failure: Director parties (command_retry) and
-- released scouts walking home (brood).
return {reissues=2,spacing=60}
