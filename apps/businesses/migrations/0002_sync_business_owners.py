from django.conf import settings
from django.db import migrations


def sync_business_owners(apps, schema_editor):
    business = apps.get_model("businesses", "Business")
    user = apps.get_model(settings.AUTH_USER_MODEL)
    user.objects.filter(pk__in=business.objects.values("owner_id")).update(is_business_account=True)


class Migration(migrations.Migration):
    dependencies = [("businesses", "0001_initial"), migrations.swappable_dependency(settings.AUTH_USER_MODEL)]
    operations = [migrations.RunPython(sync_business_owners, migrations.RunPython.noop)]
