// Set your input to Switch and in Detached mode for this code to function correctly.
Shelly.addStatusHandler(function(e) {
  if (e.component === "input:0" && e.delta.state === true) {
    
    Shelly.call("Switch.set", {'id': 0, 'on': false});
    Shelly.call("Switch.set", {'id': 1, 'on': false});
    Shelly.call("Switch.set", {'id': 0, 'on': true});
  }
  else if (e.component === "input:1" && e.delta.state === true){
    Shelly.call("Switch.set", {'id': 0, 'on': false});
    Shelly.call("Switch.set", {'id': 1, 'on': false});
    Shelly.call("Switch.set", {'id': 1, 'on': true});
  }
});
