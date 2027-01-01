# Copy to terraform.tfvars (git-ignored) and replace both values.

# Your public IPv4 address: curl https://checkip.amazonaws.com
my_ip_cidr = "203.0.113.10/32"

# Short SHA of the commit the image was built from: git rev-parse --short HEAD
image_tag = "abc1234"
