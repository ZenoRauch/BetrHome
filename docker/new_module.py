"""Create an empty Frappe app with Frappe's own template.

Runs inside a throwaway container: new_module.py <name> <title> <target folder>
"""

import sys

import frappe
from frappe.utils.boilerplate import _create_app_boilerplate

name, title, target = sys.argv[1:4]

_create_app_boilerplate(
	target,
	frappe._dict(
		app_name=name,
		app_title=title,
		app_description=f"{title} module for BetrHome",
		app_publisher="BetrHome",
		app_email="betrhome@example.com",
		app_license="apache-2.0",
		create_github_workflow=False,
		branch_name="main",
	),
	no_git=True,
)
