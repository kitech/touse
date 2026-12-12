function bigoDetect() {
	var out = ['js:on'];

	function flag(name, ok) {
		out.push(name + ':' + (ok ? '1' : '0'));
	}

	try {
		flag('gid', typeof document.getElementById === 'function');
	} catch (e) {
		flag('gid', false);
	}
	try {
		flag('tag', typeof document.getElementsByTagName === 'function');
	} catch (e) {
		flag('tag', false);
	}
	try {
		var all = document.getElementById('bigo-check-all');
		flag('ael', typeof all.addEventListener === 'function');
	} catch (e) {
		flag('ael', false);
	}
	try {
		var all2 = document.getElementById('bigo-check-all');
		flag('oc', 'onclick' in all2);
	} catch (e) {
		flag('oc', false);
	}
	try {
		var box = document.createElement('input');
		box.checked = true;
		flag('chk', box.checked === true);
	} catch (e) {
		flag('chk', false);
	}
	try {
		var div = document.createElement('div');
		div.innerHTML = '<b></b>';
		flag('ih', div.firstElementChild != null);
	} catch (e) {
		flag('ih', false);
	}
	try {
		flag('json', typeof JSON !== 'undefined');
	} catch (e) {
		flag('json', false);
	}
	return out.join(' ');
}

function bigoShowDetect() {
	var s = '[' + bigoDetect() + ']';
	try {
		var el = document.getElementById('bigo-detect');
		if (el) {
			el.innerHTML = s;
		}
	} catch (e) {
	}
}

bigoShowDetect();
