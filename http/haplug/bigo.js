(function () {
	function setAll(value) {
		var form = document.getElementById('bigo-form');
		if (!form) {
			return;
		}
		var inputs = form.getElementsByTagName('input');
		for (var i = 0; i < inputs.length; i++) {
			if (inputs[i].type === 'checkbox' && inputs[i].name === 'engine') {
				inputs[i].checked = value;
			}
		}
	}

	var all = document.getElementById('bigo-check-all');
	if (all) {
		all.onclick = function () {
			setAll(true);
			return false;
		};
	}

	var none = document.getElementById('bigo-check-none');
	if (none) {
		none.onclick = function () {
			setAll(false);
			return false;
		};
	}
})();
